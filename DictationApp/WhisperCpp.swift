import Foundation
import AppKit
import NaturalLanguage

enum WhisperCppError: Error {
    case serverNotRunning
    case modelNotFound
    case cliNotFound
}

/// Reads an integer sysctl (e.g. hw.perflevel0.physicalcpu for the performance-core count).
func sysctlInt(_ name: String) -> Int64? {
    var value: Int64 = 0
    var size = MemoryLayout<Int64>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
}

enum DictationDiagnostics {
    private static let lock = NSLock()
    private static let dateFormatter = ISO8601DateFormatter()

    static var isEnabled: Bool {
        if UserDefaults.standard.object(forKey: "diagnosticLoggingEnabled") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "diagnosticLoggingEnabled")
    }

    static var logDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DictationApp", isDirectory: true)
    }

    static var fragmentMergeEnabled: Bool {
        UserDefaults.standard.bool(forKey: "fragmentMergeEnabled")
    }

    static func record(_ event: String, fields: [String: Any] = [:]) {
        guard isEnabled else { return }

        var payload = fields
        let timestamp = dateFormatter.string(from: Date())
        payload["event"] = event
        payload["timestamp"] = timestamp
        payload["app_version"] = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        payload["build"] = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"

        do {
            try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
            let day = String(timestamp.prefix(10))
            let file = logDirectory.appendingPathComponent("diagnostics-\(day).jsonl")
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            guard var line = String(data: data, encoding: .utf8) else { return }
            line.append("\n")

            lock.lock()
            defer { lock.unlock() }

            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            if let lineData = line.data(using: .utf8) {
                handle.write(lineData)
            }
        } catch {
            NSLog("DictationApp: [DIAG] failed to write diagnostic log: %@", error.localizedDescription)
        }
    }
}

/// Manages a whisper.cpp server process and transcribes via HTTP.
/// Model stays loaded in memory — inference is fast (~2-3s for 20s of audio). WhisperServerKeeper
/// decides when the process lives: it is stopped after a long idle and restarted on demand.
class WhisperCppServer {
    let modelPath: String
    let serverPath: String
    let port: Int
    private var serverProcess: Process?

    init(modelPath: String, serverPath: String, port: Int = 8178) throws {
        guard FileManager.default.fileExists(atPath: serverPath) else {
            throw WhisperCppError.cliNotFound
        }
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw WhisperCppError.modelNotFound
        }
        self.modelPath = modelPath
        self.serverPath = serverPath
        self.port = port
    }

    /// Kill any whisper-server left listening on our port by a previous app instance that was
    /// force-quit or crashed (macOS does not reap child processes on parent exit). Without this,
    /// idle servers accumulate across restarts — each holds the model in RAM (~280MB) and competes
    /// for CPU, which makes live transcription randomly slow.
    static func killOrphanServers(port: Int) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        task.arguments = ["-f", "whisper-server.*--port \(port)"]
        try? task.run()
        task.waitUntilExit()
    }

    var isRunning: Bool { serverProcess?.isRunning ?? false }

    /// Start the server process in background. Model loads once. `cleanupOrphans` is for the
    /// launch path; a restart after the idle stop has no orphans and skips the 200 ms wait.
    func start(cleanupOrphans: Bool = true) {
        guard serverProcess == nil else { return }
        if cleanupOrphans {
            Self.killOrphanServers(port: port)
            usleep(200_000) // let killed servers release the port before we bind
        }

        // Use the machine's performance cores. Measured on M1 Pro (8 P-cores): a 16s clip
        // transcribes in ~1.8s at 8 threads vs ~3.7s at 4 — the old "4 is optimal" was wrong.
        let perfCores = Int(sysctlInt("hw.perflevel0.physicalcpu") ?? 0)
        let maxThreads = max(4, min(perfCores == 0 ? ProcessInfo.processInfo.activeProcessorCount : perfCores, 10))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: serverPath)
        process.arguments = [
            "-m", modelPath,
            "--port", String(port),
            "-t", String(maxThreads),
            "-fa",              // flash attention — faster inference on Apple Silicon
            "--split-on-word",  // if wrapping is re-enabled, never split inside a word
            "--max-len", "500", // keep server-side line breaks away from normal dictation words
            "--beam-size", "1", // greedy decoding — ~50% faster, quality same for dictation
            "--best-of", "1",   // no sampling candidates
            "--no-speech-thold", "0.3",
            "--language", "auto", // per-request language selects auto/pt/en/es
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            serverProcess = process
            NSLog("DictationApp: [WCPP] server started on port %d (PID %d)", port, process.processIdentifier)
        } catch {
            NSLog("DictationApp: [WCPP] failed to start server: %@", error.localizedDescription)
        }
    }

    /// Stop the server process (returns at once; used at app termination).
    func stop() {
        guard let process = serverProcess else { return }
        serverProcess = nil
        process.terminate()
        NSLog("DictationApp: [WCPP] server stopped")
    }

    /// Stop and wait until the process is gone, so a restart can bind the port again.
    func stopAndWait() async {
        guard let process = serverProcess else { return }
        stop()
        for _ in 0..<40 where process.isRunning {   // up to 2 s
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    /// Wait for the server to be ready (model loaded).
    func waitUntilReady(timeout: TimeInterval = 120) async -> Bool {
        let start = Date()
        let url = URL(string: "http://127.0.0.1:\(port)/health")!
        while Date().timeIntervalSince(start) < timeout {
            var request = URLRequest(url: url)
            request.timeoutInterval = 2
            let ok: Bool
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                ok = (response as? HTTPURLResponse)?.statusCode == 200
            } catch {
                ok = false
            }
            if ok {
                NSLog("DictationApp: [WCPP] server ready (%.1fs)", Date().timeIntervalSince(start))
                return true
            }
            if Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)   // the model loads in 1-3 s; polling at 1 s added up to 1 s
        }
        NSLog("DictationApp: [WCPP] server not ready after %.0fs", timeout)
        return false
    }

    /// Transcribe 16kHz mono Float samples via HTTP POST to the server.
    func transcribe(samples: [Float],
                    language: String = TranscriptionLanguage.current.whisperCode,
                    prompt: String? = nil) async -> String {
        let diagnosticID = UUID().uuidString
        let duration = Double(samples.count) / 16000.0
        NSLog("DictationApp: [WCPP] transcribing %d samples (%.1fs) via server",
              samples.count, duration)
        DictationDiagnostics.record("whisper_request", fields: [
            "diagnostic_id": diagnosticID,
            "sample_count": samples.count,
            "duration_seconds": duration,
            "language": language,
            "split_on_word": true,
            "no_timestamps": false,
            "max_len": 500
        ])

        // Build WAV data in memory (no disk I/O)
        let wavData = WhisperCppServer.wavData(from: samples)

        // Build multipart form request
        let boundary = UUID().uuidString
        let url = URL(string: "http://127.0.0.1:\(port)/inference")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = max(120, min(1_800, duration * 12 + 60))

        var body = Data()
        // File field
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wavData)
        body.append("\r\n".data(using: .utf8)!)
        appendFormField(name: "response_format", value: "text", boundary: boundary, to: &body)
        appendFormField(name: "language", value: language, boundary: boundary, to: &body)
        appendFormField(name: "split_on_word", value: "true", boundary: boundary, to: &body)
        appendFormField(name: "max_len", value: "500", boundary: boundary, to: &body)
        appendFormField(name: "temperature", value: "0", boundary: boundary, to: &body)
        let promptText = prompt ?? Self.defaultPrompt(for: language)
        if !promptText.isEmpty {
            appendFormField(name: "prompt", value: promptText, boundary: boundary, to: &body)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body

        var responseText = ""
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            if let text = String(data: data, encoding: .utf8) {
                responseText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } catch {
            NSLog("DictationApp: [WCPP] HTTP error: %@", error.localizedDescription)
            DictationDiagnostics.record("whisper_error", fields: [
                "diagnostic_id": diagnosticID,
                "duration_seconds": duration,
                "error": error.localizedDescription
            ])
        }

        let lines = responseText.components(separatedBy: "\n")
        var cleaned = Self.stripQuotes(Self.joinTranscriptionParts(lines))

        let normalizedText = cleaned
        let mergeEnabled = DictationDiagnostics.fragmentMergeEnabled
        if mergeEnabled {
            // Optional repair for words split by the tokenizer (e.g. "mens agem" -> "mensagem").
            // Disabled by default while we validate whether Whisper's direct output is already better.
            cleaned = WhisperCppServer.mergeFragmentedWords(cleaned)
        }
        cleaned = TextCleaner.fixNames(cleaned)

        NSLog("DictationApp: [WCPP] server returned %d chars: '%@'", cleaned.count, String(cleaned.prefix(100)))
        DictationDiagnostics.record("whisper_response", fields: [
            "diagnostic_id": diagnosticID,
            "raw_text": responseText,
            "normalized_text": normalizedText,
            "cleaned_text": cleaned,
            "fragment_merge_enabled": mergeEnabled,
            "raw_length": responseText.count,
            "cleaned_length": cleaned.count,
            "line_count": lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        ])
        return cleaned
    }

    private func appendFormField(name: String, value: String, boundary: String, to body: inout Data) {
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(value)\r\n".data(using: .utf8)!)
    }

    static func defaultPrompt(for language: String) -> String {
        switch language {
        case "pt":
            return "Ditado em português do Brasil. Use palavras completas, ortografia correta e pontuação adequada. Preserve nomes próprios, marcas e termos técnicos em inglês quando forem ditos. Nome frequente: Sileide."
        case "en":
            return "Dictation in English. Use complete words, correct spelling and proper punctuation."
        case "es":
            return "Dictado en español. Usa palabras completas, ortografía correcta y puntuación adecuada."
        default:
            return ""
        }
    }

    // Whisper wraps a sentence spoken in another language in quotes. Diego prefers to
    // type the quotes himself when dictating a citation, so drop them here.
    static func stripQuotes(_ text: String) -> String {
        var out = text
        for q in ["\"", "\u{201C}", "\u{201D}", "\u{201E}", "\u{00AB}", "\u{00BB}"] {
            out = out.replacingOccurrences(of: q, with: "")
        }
        return out.replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func joinTranscriptionParts(_ parts: [String]) -> String {
        var result = ""
        for part in parts {
            var text = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            if result.isEmpty {
                result = text
                continue
            }

            if !endsSentence(result) {
                text = lowercasedForContinuation(text)
            }
            result += " " + text
        }
        return result
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return false }
        return last == "." || last == "?" || last == "!" || last == "…"
    }

    private static func lowercasedForContinuation(_ text: String) -> String {
        guard let firstIndex = text.firstIndex(where: { $0.isLetter }) else { return text }
        let firstWord = text[firstIndex...].prefix { $0.isLetter }
        if firstWord == "I" { return text }
        if firstWord.count >= 2 && firstWord.count <= 5 && firstWord.allSatisfy({ $0.isUppercase }) { return text }

        var out = text
        out.replaceSubrange(firstIndex...firstIndex, with: String(out[firstIndex]).lowercased())
        return out
    }

    deinit {
        stop()
    }

    // MARK: - Word fragment merger

    /// Merge tokenizer-split words using macOS spell checker + language detection.
    /// Detects the dominant language first, then checks spelling in that language.
    /// Merges when at least one fragment is misspelled and the joined word is valid.
    // Suffixes/endings that never start a standalone word — bypass spell check for these.
    private static let knownSuffixes: Set<String> = [
        // Portuguese endings
        "ção", "ções", "são", "sões", "nhão", "nhões", "agem", "mente",
        "ação", "ações",                        // documentação, informação, etc.
        "amento", "amentos", "imento", "imentos", // pagamento, requerimento, etc.
        "ário", "ária", "ários", "árias", "dade", "tura",
        "amente", "iamente",                    // obrigatoriamente, rapidamente, etc.
        "eiro", "eira", "eiros", "eiras",
        "entes", "ores", "oras", "idos", "idas",
        "ando", "endo", "indo",
        "ingo", "ingos", "inga", "ingas",       // domingo, flamingo, etc.
        "inho", "inha", "inhos", "inhas",
        "zinho", "zinha", "zinhos", "zinhas",
        "ado", "ada", "ados", "adas",           // bacharelado, qualificado, etc.
        "ificado", "ificada", "ificados", "ificadas",
        "quela", "quele", "quelas", "queles",   // naquela, naquele (contrações)
        // English endings
        "tion", "tions", "ness", "ment", "ments",
    ]

    static func mergeFragmentedWords(_ text: String) -> String {
        let checker = NSSpellChecker.shared
        let words = text.components(separatedBy: " ")
        guard words.count >= 2 else { return text }

        let lang = normalizedLanguage(for: text)
        NSLog("DictationApp: [WCPP] mergeFragmentedWords: detected language '%@'", lang)

        var result: [String] = []
        var i = 0
        while i < words.count {
            if i + 1 < words.count {
                let a = words[i]
                // Detach trailing punctuation from the second fragment ("ian." → "ian" + ".")
                // so a sentence-final split like "Líl ian." can still merge, then reattach it.
                let bRaw = words[i + 1]
                let bCore = String(bRaw.unicodeScalars.prefix { CharacterSet.letters.contains($0) })
                let bTrail = String(bRaw.dropFirst(bCore.count))
                let joined = a + bCore

                let aLetters = a.allSatisfy { $0.isLetter }
                let bLetters = !bCore.isEmpty && bCore.allSatisfy { $0.isLetter }
                let bIsSuffix = knownSuffixes.contains(bCore.lowercased())

                // Known suffix: always attempt merge (bypasses length limit and spell check on b).
                // Regular fragment: both short, check spelling.
                let couldBeFragment = aLetters && bLetters && a.count >= 2
                    && (bIsSuffix || (a.count <= 9 && joined.count <= 18))

                if couldBeFragment {
                    // A fragment counts as a split-signal when misspelled in the DETECTED
                    // language only (no Portuguese fallback) — otherwise a foreign-looking
                    // fragment like "document" gets masked as valid and the merge is skipped.
                    let aMisspelled = !bIsSuffix && !isSpelled(a, lang: lang, checker: checker, allowPortugueseFallback: false)
                    let bMisspelled = bIsSuffix || !isSpelled(bCore, lang: lang, checker: checker, allowPortugueseFallback: false)

                    if aMisspelled || bMisspelled || shouldTryPortugueseJoin(a: a, b: bCore, joined: joined, lang: lang, checker: checker) {
                        if let merged = resolveMerge(a: a, b: bCore, joined: joined, bIsSuffix: bIsSuffix, lang: lang, checker: checker) {
                            NSLog("DictationApp: [WCPP] merged: '%@' + '%@' → '%@' [%@]", a, bRaw, merged + bTrail, lang)
                            result.append(merged + bTrail)
                            i += 2
                            continue
                        }
                    }
                }
            }
            result.append(words[i])
            i += 1
        }
        return result.joined(separator: " ")
    }

    /// True if `word` is spelled correctly in `lang`. When `allowPortugueseFallback`
    /// is true, also accept words valid in Portuguese (used to validate a merged word);
    /// when false, judge strictly in the detected language (used to flag split fragments).
    private static func isSpelled(_ word: String, lang: String, checker: NSSpellChecker,
                                  allowPortugueseFallback: Bool = true) -> Bool {
        func ok(_ l: String) -> Bool {
            checker.checkSpelling(of: word, startingAt: 0, language: l, wrap: false,
                                  inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
        if ok(lang) { return true }
        return allowPortugueseFallback && lang != "pt" && ok("pt")
    }

    /// Some bad splits are two valid standalone words in the spell checker, e.g.
    /// "client e" -> "cliente", "process o" -> "processo".
    /// Only do this for Portuguese-biased text and only when the joined form is a
    /// valid Portuguese word, otherwise common phrases such as "com o" are unsafe.
    private static func shouldTryPortugueseJoin(a: String, b: String, joined: String,
                                                lang: String, checker: NSSpellChecker) -> Bool {
        guard lang == "pt" else { return false }
        guard a.count >= 3, b.count <= 3, joined.count <= 18 else { return false }

        let lowerA = a.lowercased()
        let lowerB = b.lowercased()
        let standaloneSecondWords: Set<String> = [
            "do", "da", "de", "dos", "das",
            "no", "na", "nos", "nas",
            "ao", "aos", "às"
        ]
        if standaloneSecondWords.contains(lowerB)
            && isSpelled(a, lang: "pt_BR", checker: checker, allowPortugueseFallback: true) {
            return false
        }

        let unsafePairs: Set<String> = [
            "com o", "com a", "com os", "com as",
            "por o", "por a", "por os", "por as"
        ]
        guard !unsafePairs.contains("\(lowerA) \(lowerB)") else { return false }

        return isSpelled(joined, lang: "pt_BR", checker: checker, allowPortugueseFallback: true)
            || isSpelled(joined, lang: "pt", checker: checker, allowPortugueseFallback: false)
    }

    /// Strip diacritics (e.g. "rápida" → "rapida"), using Brazilian Portuguese rules.
    private static func deaccent(_ s: String) -> String {
        s.folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
    }

    /// Resolve the correct merged spelling of two fragments, or nil if no confident merge.
    /// Order: (1) naive join, (2) base with accent dropped — pt adverbs drop the base
    /// accent ("rápida"+"mente" → "rapidamente"), (3) spell-checker suggestion, accepted
    /// only if it keeps the suffix and shares the base's stem so we never invent a new word.
    private static func resolveMerge(a: String, b: String, joined: String,
                                     bIsSuffix: Bool, lang: String, checker: NSSpellChecker) -> String? {
        // 1. Naive concatenation already valid.
        if isSpelled(joined, lang: lang, checker: checker) { return joined }
        guard bIsSuffix else { return nil }  // only known suffixes get the extra repair attempts

        // 2. Drop the base's accent.
        let deAccented = deaccent(a) + b
        if deAccented != joined && isSpelled(deAccented, lang: lang, checker: checker) {
            return deAccented
        }

        // 3. Spell-checker suggestion, guarded by suffix + stem match.
        let bLower = b.lowercased()
        let stem = String(deaccent(a).lowercased().prefix(3))
        let langsToTry = lang == "pt" ? ["pt_BR", "pt"] : [lang, "pt_BR", "pt"]
        let ns = joined as NSString
        for l in langsToTry {
            let guesses = checker.guesses(forWordRange: NSRange(location: 0, length: ns.length),
                                          in: joined, language: l, inSpellDocumentWithTag: 0) ?? []
            for g in guesses {
                let gLower = g.lowercased()
                if gLower.hasSuffix(bLower)
                    && deaccent(gLower).hasPrefix(stem)
                    && abs(g.count - joined.count) <= 3 {
                    return g
                }
            }
        }
        return nil
    }

    /// Detect dominant language, then normalize toward the app's primary dictation
    /// language. NLLanguageRecognizer often returns ca/it/es for short Portuguese
    /// fragments, which makes spell-check based joining choose the wrong spelling.
    private static func normalizedLanguage(for text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let raw = recognizer.dominantLanguage?.rawValue else { return "pt" }
        switch raw {
        case "pt", "en":
            return raw
        default:
            return "pt"
        }
    }

    // MARK: - WAV helper

    /// Build WAV data in memory — no disk I/O needed.
    static func wavData(from samples: [Float]) -> Data {
        let sr: Int32 = 16000
        let bitsPerSample: Int16 = 16
        let numChannels: Int16 = 1
        let dataSize = Int32(samples.count * 2)
        let fileSize = 36 + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))
        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: withUnsafeBytes(of: fileSize.littleEndian) { Array($0) })
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.append(contentsOf: withUnsafeBytes(of: Int32(16).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: Int16(1).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: numChannels.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: sr.littleEndian) { Array($0) })
        let byteRate = sr * Int32(numChannels) * Int32(bitsPerSample / 8)
        data.append(contentsOf: withUnsafeBytes(of: byteRate.littleEndian) { Array($0) })
        let blockAlign = numChannels * (bitsPerSample / 8)
        data.append(contentsOf: withUnsafeBytes(of: blockAlign.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: bitsPerSample.littleEndian) { Array($0) })
        data.append(contentsOf: "data".utf8)
        data.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Array($0) })

        for s in samples {
            let clamped = max(-1.0, min(1.0, s))
            let int16 = Int16(clamped * 32767.0)
            data.append(contentsOf: withUnsafeBytes(of: int16.littleEndian) { Array($0) })
        }

        return data
    }

    static func saveWav(samples: [Float], to url: URL) {
        let sr: Int32 = 16000
        let bitsPerSample: Int16 = 16
        let numChannels: Int16 = 1
        let dataSize = Int32(samples.count * 2)
        let fileSize = 36 + dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))
        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: withUnsafeBytes(of: fileSize.littleEndian) { Array($0) })
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.append(contentsOf: withUnsafeBytes(of: Int32(16).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: Int16(1).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: numChannels.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: sr.littleEndian) { Array($0) })
        let byteRate = sr * Int32(numChannels) * Int32(bitsPerSample / 8)
        data.append(contentsOf: withUnsafeBytes(of: byteRate.littleEndian) { Array($0) })
        let blockAlign = numChannels * (bitsPerSample / 8)
        data.append(contentsOf: withUnsafeBytes(of: blockAlign.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: bitsPerSample.littleEndian) { Array($0) })
        data.append(contentsOf: "data".utf8)
        data.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Array($0) })

        for s in samples {
            let clamped = max(-1.0, min(1.0, s))
            let int16 = Int16(clamped * 32767.0)
            data.append(contentsOf: withUnsafeBytes(of: int16.littleEndian) { Array($0) })
        }

        try? data.write(to: url)
    }
}

/// Batch/file transcription via the bundled `whisper-cli` (the same whisper.cpp engine that powers
/// live dictation). Used INSTEAD of WhisperKit for file & Voice-Memos transcription because
/// WhisperKit's CoreML model load deadlocks on macOS 26.x (`MLE5ProgramLibrary.lazyInitQueue`).
/// It runs as a separate process, handles multi-hour files, and emits timestamped segments via `-oj`.
/// Owns the whisper-server process used by dictation. The server keeps the model in memory
/// (~700 MB), so after `idleTimeout` without a dictation it is stopped and brought back on the
/// next one: `prewarm()` when a recording starts (the model loads while the user speaks) and
/// `ensure()` before the final pass.
final class WhisperServerKeeper: @unchecked Sendable {  // state guarded by `lock`
    /// Minutes without a dictation before the server is stopped; `whisperServerIdleMinutes` overrides it.
    static var idleTimeout: TimeInterval {
        let minutes = UserDefaults.standard.double(forKey: "whisperServerIdleMinutes")
        return (minutes > 0 ? minutes : 30) * 60
    }

    private let modelPath: String
    private let serverPath: String
    private let lock = NSLock()
    private var server: WhisperCppServer?                 // running and ready
    private var pending: WhisperCppServer?                // launched, still loading the model
    private var starting: Task<WhisperCppServer?, Never>?
    private var idleStop: Task<Void, Never>?
    private var lastUse = Date()

    init(modelPath: String, serverPath: String) {
        self.modelPath = modelPath
        self.serverPath = serverPath
    }

    /// Marks the server as in use; the idle countdown restarts from now.
    func touch() {
        lock.withLock { lastUse = Date() }
        scheduleIdleStop()
    }

    /// Starts the server without waiting for it.
    func prewarm() {
        Task(priority: .userInitiated) { _ = await ensure() }
    }

    /// The ready server, starting one when there is none (first use, after the idle stop, or
    /// after a crash). Nil when it fails to come up.
    func ensure(timeout: TimeInterval = 60, cleanupOrphans: Bool = false) async -> WhisperCppServer? {
        enum Step { case ready(WhisperCppServer), join(Task<WhisperCppServer?, Never>) }
        let step: Step = lock.withLock {
            lastUse = Date()
            if let server, server.isRunning { return .ready(server) }
            server = nil
            if let starting { return .join(starting) }
            let task = Task<WhisperCppServer?, Never> { [self] in
                let began = ProcessInfo.processInfo.systemUptime
                guard let s = try? WhisperCppServer(modelPath: modelPath, serverPath: serverPath) else { return nil }
                lock.withLock { pending = s }
                s.start(cleanupOrphans: cleanupOrphans)
                let ready = await s.waitUntilReady(timeout: timeout)
                lock.withLock { pending = nil }
                guard ready else { s.stop(); return nil }
                if !cleanupOrphans {   // a restart: record what the user waited for
                    DictationDiagnostics.record("whisper_server_restart", fields: [
                        "seconds": ProcessInfo.processInfo.systemUptime - began
                    ])
                }
                return s
            }
            starting = task
            return .join(task)
        }
        switch step {
        case .ready(let s):
            scheduleIdleStop()
            return s
        case .join(let task):
            let result = await task.value
            lock.withLock {
                if starting == task { starting = nil; server = result }
            }
            if result != nil { scheduleIdleStop() }
            return result
        }
    }

    private func scheduleIdleStop() {
        let task = Task.detached(priority: .background) { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.idleTimeout * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.stopIfIdle()
        }
        let previous: Task<Void, Never>? = lock.withLock {
            defer { idleStop = task }
            return idleStop
        }
        previous?.cancel()
    }

    private func stopIfIdle() async {
        let victim: WhisperCppServer? = lock.withLock {
            guard Date().timeIntervalSince(lastUse) >= Self.idleTimeout, let s = server else { return nil }
            server = nil
            return s
        }
        guard let victim else { return }
        NSLog("DictationApp: [WCPP] no dictation for %.0f min; stopping the server to free its memory",
              Self.idleTimeout / 60)
        DictationDiagnostics.record("whisper_server_idle_stop")
        await victim.stopAndWait()
    }

    /// App termination: nothing of ours may outlive the app.
    func shutdown() {
        let (ready, loading): (WhisperCppServer?, WhisperCppServer?) = lock.withLock {
            idleStop?.cancel()
            starting?.cancel()
            defer { server = nil; pending = nil }
            return (server, pending)
        }
        ready?.stop()
        loading?.stop()
    }
}

/// One-shot flag a waiter can await; safe to fire from any thread, before or after the wait starts.
private final class ExitSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    private var waiter: CheckedContinuation<Void, Never>?

    func fire() {
        let w: CheckedContinuation<Void, Never>? = lock.withLock {
            fired = true
            defer { waiter = nil }
            return waiter
        }
        w?.resume()
    }

    func wait() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let done: Bool = lock.withLock {
                if fired { return true }
                waiter = cont
                return false
            }
            if done { cont.resume() }
        }
    }
}

extension Process {
    /// Launches and waits for exit through `terminationHandler`. `waitUntilExit` parks a run loop
    /// and missed the exit of a whisper-cli killed right after launch: the wait never returned,
    /// the meeting queue stayed busy for a day and its stderr reader spun at 100% CPU.
    /// Cancelling the task sends SIGTERM, then SIGKILL two seconds later if the process lingers.
    func runUntilExit() async throws {
        let exited = ExitSignal()
        terminationHandler = { _ in exited.fire() }
        do { try run() } catch {
            terminationHandler = nil
            throw error
        }
        await withTaskCancellationHandler {
            await exited.wait()
        } onCancel: {
            if isRunning { terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
                if isRunning { kill(processIdentifier, SIGKILL) }
            }
        }
        terminationHandler = nil
    }
}

enum WhisperCppCLI {

    struct Segment {
        let start: Double   // seconds
        let end: Double     // seconds
        let text: String
    }

    enum CLIError: LocalizedError {
        case binaryMissing, modelMissing, failed(Int32), noOutput
        var errorDescription: String? {
            switch self {
            case .binaryMissing: return "whisper-cli não encontrado no app"
            case .modelMissing:  return "modelo whisper.cpp não encontrado"
            case .failed(let c): return "whisper-cli falhou (código \(c))"
            case .noOutput:      return "whisper-cli não gerou saída"
            }
        }
    }

    static var cliPath: String { (Bundle.main.resourcePath ?? "") + "/whisper-cli" }
    static var modelPath: String {
        NSHomeDirectory() + "/Documents/huggingface/models/whisper.cpp/ggml-large-v3-turbo-q5_0.bin"
    }

    /// Transcribe a 16 kHz mono WAV into timestamped segments. `onProgress` receives 0–100.
    static func transcribeSegments(wav: URL,
                                   language: String = "auto",
                                   suppressNonSpeech: Bool = false,
                                   noSpeechThreshold: Float? = nil,
                                   onProgress: ((Int) -> Void)? = nil) async throws -> [Segment] {
        guard FileManager.default.isExecutableFile(atPath: cliPath) else { throw CLIError.binaryMissing }
        guard FileManager.default.fileExists(atPath: modelPath) else { throw CLIError.modelMissing }

        let outBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("wcli-\(UUID().uuidString)")
        let jsonURL = URL(fileURLWithPath: outBase.path + ".json")
        defer { try? FileManager.default.removeItem(at: jsonURL) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: cliPath)
        var arguments = [
            "-m", modelPath,
            "-f", wav.path,
            "-oj", "-of", outBase.path,
            "-l", language,
            "-t", String(max(4, min(Int(sysctlInt("hw.perflevel0.physicalcpu") ?? 8), 10))),
            "-bs", "1", "-bo", "1",   // greedy: fast, fine for transcription
            "--print-progress",
        ]
        if suppressNonSpeech { arguments.append("--suppress-nst") }
        if let noSpeechThreshold { arguments += ["--no-speech-thold", String(noSpeechThreshold)] }
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        proc.standardError = errPipe

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            // At EOF Foundation keeps calling the handler with empty data; left armed, that loop
            // took a whole core for hours. Disarm here and again below, whatever the exit path.
            if data.isEmpty { handle.readabilityHandler = nil; return }
            guard let onProgress, let s = String(data: data, encoding: .utf8) else { return }
            for line in s.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                if let r = line.range(of: "progress = ") {
                    let digits = line[r.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }  // "progress =  33%" is space-padded
                    if let pct = Int(digits) { onProgress(min(pct, 99)) }
                }
            }
        }

        defer { errPipe.fileHandleForReading.readabilityHandler = nil }

        try await proc.runUntilExit()
        try Task.checkCancellation()

        guard proc.terminationStatus == 0 else { throw CLIError.failed(proc.terminationStatus) }
        guard let raw = try? Data(contentsOf: jsonURL) else { throw CLIError.noOutput }
        // Whisper can emit invalid UTF-8 (a hallucinated multibyte char cut mid-sequence), which
        // makes the whole JSON unreadable. Replace the bad bytes instead of losing the transcript.
        let data = Data(String(decoding: raw, as: UTF8.self).utf8)

        struct Out: Decodable {
            struct Seg: Decodable {
                struct Offsets: Decodable { let from: Int; let to: Int }
                let offsets: Offsets
                let text: String
            }
            let transcription: [Seg]
        }
        let out = try JSONDecoder().decode(Out.self, from: data)
        return out.transcription.map {
            Segment(start: Double($0.offsets.from) / 1000.0,
                    end: Double($0.offsets.to) / 1000.0,
                    text: $0.text)
        }
    }
}
