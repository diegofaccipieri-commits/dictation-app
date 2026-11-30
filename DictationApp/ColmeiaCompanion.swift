import AppKit
import CryptoKit
import os

/// Instala o app Colmeia para quem usa o DictationApp. O Colmeia é grande (Electron), então
/// não vai embutido: é baixado uma vez da release dele e depois se atualiza sozinho.
enum ColmeiaCompanion {
    static let bundleID = "com.colmeia.app"
    static let appName = "Colmeia.app"
    static let releaseURL = URL(string: "https://api.github.com/repos/diegofaccipieri-commits/colmeia-app/releases/latest")!
    /// Gravada depois da primeira instalação: quem apagar o Colmeia não o recebe de novo.
    static let doneKey = "colmeiaInstallDone"

    private static let queue = DispatchQueue(label: "com.diego.dictationapp.colmeia-companion")
    private static let log = Logger(subsystem: "com.diego.dictationapp", category: "colmeia")

    struct Asset: Equatable {
        let url: URL
        /// SHA-256 em hexadecimal, quando a release informa.
        let sha256: String?
    }

    enum InstallError: LocalizedError {
        case noAsset, download(String), checksum, unzip, wrongApp, occupied(String)

        var errorDescription: String? {
            switch self {
            case .noAsset: return "a release do Colmeia não tem o arquivo deste Mac"
            case .download(let why): return "download falhou: \(why)"
            case .checksum: return "o arquivo baixado não confere com a release"
            case .unzip: return "não foi possível abrir o arquivo baixado"
            case .wrongApp: return "o arquivo baixado não é o Colmeia"
            case .occupied(let path): return "\(path) já existe e não é o Colmeia; não foi alterado"
            }
        }
    }

    /// Chamar na abertura. Não faz nada se já instalou uma vez ou se o Colmeia já existe no Mac.
    static func installIfMissing(isBusy: @escaping () -> Bool = { false }) {
        #if arch(arm64)
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
            defaults.set(true, forKey: doneKey)
            return
        }
        queue.async {
            do {
                let installed = try downloadAndInstall(into: URL(fileURLWithPath: "/Applications"))
                defaults.set(true, forKey: doneKey)
                log.info("Colmeia instalado em \(installed.path, privacy: .public)")
                DispatchQueue.main.async {
                    // Não abre janela no meio de uma gravação; o app já fica na pasta Aplicativos.
                    guard !isBusy() else { return }
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = false
                    NSWorkspace.shared.openApplication(at: installed, configuration: configuration) { _, _ in }
                }
            } catch {
                // Sem a chave gravada, tenta de novo na próxima abertura.
                log.error("Colmeia: \(error.localizedDescription, privacy: .public)")
            }
        }
        #endif
    }

    /// O zip de Apple Silicon dentro da release. (Função pura, para teste.)
    static func asset(inRelease data: Data) -> Asset? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = json["assets"] as? [[String: Any]] else { return nil }
        for item in assets {
            guard let name = item["name"] as? String, name.hasSuffix("-mac-arm64.zip"),
                  let link = item["browser_download_url"] as? String, let url = URL(string: link),
                  url.scheme == "https" else { continue }
            let digest = (item["digest"] as? String).flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil }
            return Asset(url: url, sha256: digest)
        }
        return nil
    }

    /// Baixa, confere e coloca o Colmeia em `directory`. Bloqueia até terminar. Devolve onde ficou.
    @discardableResult
    static func downloadAndInstall(into directory: URL, fileManager: FileManager = .default) throws -> URL {
        let target = directory.appendingPathComponent(appName)
        if fileManager.fileExists(atPath: target.path) {
            guard Bundle(url: target)?.bundleIdentifier == bundleID else { throw InstallError.occupied(target.path) }
            return target
        }

        let work = fileManager.temporaryDirectory.appendingPathComponent("colmeia-\(UUID().uuidString)")
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: work) }

        guard let asset = asset(inRelease: try Data(contentsOf: fetch(releaseURL, into: work, name: "release.json"))) else {
            throw InstallError.noAsset
        }
        let zip = try fetch(asset.url, into: work, name: "colmeia.zip")
        if let expected = asset.sha256, try sha256(of: zip) != expected.lowercased() { throw InstallError.checksum }

        let unpacked = work.appendingPathComponent("app")
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path]) else { throw InstallError.unzip }
        let app = unpacked.appendingPathComponent(appName)
        guard Bundle(url: app)?.bundleIdentifier == bundleID,
              run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) else { throw InstallError.wrongApp }

        // Copia para o lado e só então move: uma cópia interrompida não deixa o app pela metade.
        let staging = directory.appendingPathComponent(".\(appName).instalando")
        try? fileManager.removeItem(at: staging)
        do {
            try fileManager.copyItem(at: app, to: staging)
            try fileManager.moveItem(at: staging, to: target)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
        return target
    }

    // MARK: Privado

    private static func fetch(_ url: URL, into directory: URL, name: String) throws -> URL {
        let destination = directory.appendingPathComponent(name)
        let done = DispatchSemaphore(value: 0)
        var failure: String?
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.downloadTask(with: request) { file, response, error in
            defer { done.signal() }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let file, error == nil, status == 200 else {
                failure = error?.localizedDescription ?? "resposta \(status)"
                return
            }
            do { try FileManager.default.moveItem(at: file, to: destination) } catch { failure = error.localizedDescription }
        }.resume()
        done.wait()
        if let failure { throw InstallError.download(failure) }
        return destination
    }

    private static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
