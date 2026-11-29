import Foundation

/// Textos de duração.
public enum DurationText {
    /// Contagem regressiva, arredondada para cima: só mostra 0:00 quando acabou.
    public static func countdown(_ seconds: TimeInterval) -> String {
        clock(Int(max(0, seconds).rounded(.up)))
    }

    /// Tempo decorrido em segundos inteiros, para a barra de menu.
    public static func elapsed(_ seconds: TimeInterval) -> String {
        clock(Int(max(0, seconds).rounded(.down)))
    }

    /// Cronômetro com centésimos: `MM:SS.cc`, ou `H:MM:SS.cc` a partir de uma hora.
    public static func stopwatch(_ seconds: TimeInterval) -> String {
        let hundredths = Int((max(0, seconds) * 100 + 1e-6).rounded(.down))
        let total = hundredths / 100
        let tail = "\(two(total % 3600 / 60)):\(two(total % 60)).\(two(hundredths % 100))"
        return total >= 3600 ? "\(total / 3600):\(tail)" : tail
    }

    private static func clock(_ total: Int) -> String {
        let (hours, minutes, seconds) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0 ? "\(hours):\(two(minutes)):\(two(seconds))" : "\(minutes):\(two(seconds))"
    }

    static func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
}

/// Timer regressivo. Rodando, guarda o instante em que termina; pausado, guarda o que falta.
public struct CountdownTimer: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var label: String
    public var duration: TimeInterval
    public var sound: String
    public private(set) var endsAt: Date?
    public fileprivate(set) var pausedRemaining: TimeInterval?

    public init(id: UUID = UUID(), label: String, duration: TimeInterval, sound: String = "Glass", startedAt: Date) {
        self.id = id
        self.label = label
        self.duration = duration
        self.sound = sound
        endsAt = startedAt.addingTimeInterval(duration)
    }

    public var isRunning: Bool { endsAt != nil }

    public func remaining(at now: Date) -> TimeInterval {
        if let endsAt { return max(0, endsAt.timeIntervalSince(now)) }
        return max(0, pausedRemaining ?? 0)
    }

    public func isDue(at now: Date) -> Bool {
        endsAt.map { $0 <= now } ?? false
    }

    public mutating func pause(at now: Date) {
        guard isRunning else { return }
        pausedRemaining = remaining(at: now)
        endsAt = nil
    }

    public mutating func resume(at now: Date) {
        guard let left = pausedRemaining else { return }
        endsAt = now.addingTimeInterval(left)
        pausedRemaining = nil
    }
}

public struct Stopwatch: Codable, Equatable, Sendable {
    public struct Lap: Equatable, Sendable, Identifiable {
        public let number: Int
        public let duration: TimeInterval
        public var id: Int { number }
    }

    private var accumulated: TimeInterval = 0
    private var startedAt: Date?
    /// Tempo total no instante de cada volta marcada.
    private var lapMarks: [TimeInterval] = []

    public init() {}

    public var isRunning: Bool { startedAt != nil }

    public func elapsed(at now: Date) -> TimeInterval {
        accumulated + (startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    public mutating func start(at now: Date) {
        guard !isRunning else { return }
        startedAt = now
    }

    public mutating func stop(at now: Date) {
        guard isRunning else { return }
        accumulated = elapsed(at: now)
        startedAt = nil
    }

    public mutating func lap(at now: Date) {
        guard isRunning else { return }
        lapMarks.append(elapsed(at: now))
    }

    public mutating func reset() { self = Stopwatch() }

    /// Voltas fechadas e, por último, a volta em andamento.
    public func laps(at now: Date) -> [Lap] {
        let total = elapsed(at: now)
        guard total > 0 || !lapMarks.isEmpty else { return [] }
        let edges = [0] + lapMarks + [total]
        return (1..<edges.count).map { Lap(number: $0, duration: edges[$0] - edges[$0 - 1]) }
    }

    /// Número da volta fechada mais rápida; só existe com duas ou mais voltas fechadas.
    public var fastestLap: Int? { finishedLap(by: <) }
    public var slowestLap: Int? { finishedLap(by: >) }

    private func finishedLap(by better: (TimeInterval, TimeInterval) -> Bool) -> Int? {
        guard lapMarks.count >= 2 else { return nil }
        let edges = [0] + lapMarks
        let durations = (1..<edges.count).map { edges[$0] - edges[$0 - 1] }
        return durations.indices.min { better(durations[$0], durations[$1]) }.map { $0 + 1 }
    }
}

public struct Alarm: Codable, Equatable, Sendable, Identifiable {
    public static let snoozeMinutes = 9

    public var id: UUID
    public var hour: Int
    public var minute: Int
    public var label: String
    /// Dias da semana em que repete (1 = domingo ... 7 = sábado). Vazio: toca uma vez.
    public var weekdays: Set<Int>
    public var isEnabled: Bool
    public var sound: String
    public private(set) var snoozeUntil: Date?

    public init(
        id: UUID = UUID(), hour: Int, minute: Int, label: String, weekdays: Set<Int> = [],
        isEnabled: Bool = true, sound: String = "Glass"
    ) {
        self.id = id
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.label = label
        self.weekdays = weekdays.filter { (1...7).contains($0) }
        self.isEnabled = isEnabled
        self.sound = sound
    }

    /// Próximo toque depois de `date`: a soneca, se houver, ou a próxima ocorrência do horário.
    public func nextFire(after date: Date, calendar: Calendar) -> Date? {
        guard isEnabled else { return nil }
        if let snoozeUntil, snoozeUntil > date { return snoozeUntil }
        let time = DateComponents(hour: hour, minute: minute, second: 0)
        var cursor = date
        for _ in 0..<8 {
            guard let candidate = calendar.nextDate(after: cursor, matching: time, matchingPolicy: .nextTime) else { return nil }
            if weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: candidate)) { return candidate }
            cursor = candidate
        }
        return nil
    }

    /// Ligar ou desligar à mão cancela uma soneca pendente.
    public mutating func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        snoozeUntil = nil
    }

    public mutating func snooze(at now: Date) {
        snoozeUntil = now.addingTimeInterval(TimeInterval(Self.snoozeMinutes * 60))
        isEnabled = true
    }

    /// Depois de tocar (ou de perder a hora): a soneca acaba e o alarme de uma vez só desliga.
    public mutating func didFire() {
        snoozeUntil = nil
        if weekdays.isEmpty { isEnabled = false }
    }

    public func repeatSummary(calendar: Calendar) -> String {
        switch weekdays {
        case []: return "Uma vez"
        case Set(1...7): return "Todos os dias"
        case [2, 3, 4, 5, 6]: return "Dias úteis"
        case [1, 7]: return "Fins de semana"
        default:
            let symbols = calendar.shortWeekdaySymbols
            return Self.orderedWeekdays(calendar: calendar).filter(weekdays.contains).map { day in
                let name = symbols[day - 1].replacingOccurrences(of: ".", with: "")
                return name.prefix(1).uppercased() + name.dropFirst()
            }.joined(separator: " ")
        }
    }

    /// Dias de 1 a 7 começando no primeiro dia da semana do calendário.
    public static func orderedWeekdays(calendar: Calendar) -> [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    public func timeText(uses24Hour: Bool) -> String {
        let minutes = DurationText.two(minute)
        if uses24Hour { return "\(hour):\(minutes)" }
        return "\(hour % 12 == 0 ? 12 : hour % 12):\(minutes) \(hour < 12 ? "AM" : "PM")"
    }
}

/// Um aviso tocando: timer que terminou ou alarme na hora.
public struct Ring: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let sound: String
    /// Preenchido quando veio de um alarme (para a soneca).
    public let alarmID: UUID?
    /// Preenchido quando veio de um timer (para repetir).
    public let timer: CountdownTimer?

    public var isAlarm: Bool { alarmID != nil }
}

/// Estado de timers, cronômetro e alarmes, gravado como JSON.
public struct ClockTools: Codable, Equatable, Sendable {
    public struct Recent: Codable, Equatable, Sendable, Identifiable {
        public var duration: TimeInterval
        public var label: String
        public var sound: String
        public var id: String { "\(duration)|\(label)" }
    }

    public static let maxRecents = 6
    /// Alarme perdido por mais tempo que isto (Mac dormindo) não toca atrasado.
    public static let alarmTolerance: TimeInterval = 60

    public var timers: [CountdownTimer] = []
    public var stopwatch = Stopwatch()
    public var alarms: [Alarm] = []
    public var recents: [Recent] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timers = try c.decodeIfPresent([CountdownTimer].self, forKey: .timers) ?? []
        stopwatch = try c.decodeIfPresent(Stopwatch.self, forKey: .stopwatch) ?? Stopwatch()
        alarms = try c.decodeIfPresent([Alarm].self, forKey: .alarms) ?? []
        recents = try c.decodeIfPresent([Recent].self, forKey: .recents) ?? []
    }

    public static func decode(_ json: String?) -> ClockTools {
        guard let data = json?.data(using: .utf8) else { return ClockTools() }
        guard var tools = try? JSONDecoder().decode(ClockTools.self, from: data) else { return ClockTools() }
        tools.repair()
        return tools
    }

    /// O que vem do disco não passou pelos `init`: conserta valores fora da faixa e
    /// descarta timers em estado impossível, para nada ficar preso sem tocar.
    private mutating func repair() {
        alarms = alarms.map { alarm in
            var fixed = alarm
            fixed.hour = min(max(alarm.hour, 0), 23)
            fixed.minute = min(max(alarm.minute, 0), 59)
            fixed.weekdays = alarm.weekdays.filter { (1...7).contains($0) }
            return fixed
        }
        timers = timers.compactMap { timer in
            guard timer.duration.isFinite else { return nil }
            var fixed = timer
            if timer.endsAt != nil { fixed.pausedRemaining = nil }
            else if timer.pausedRemaining == nil { return nil }
            return fixed
        }
    }

    public func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Há algo contando na barra: o relógio precisa andar de segundo em segundo.
    public var needsSecondTick: Bool {
        stopwatch.isRunning || timers.contains(where: \.isRunning)
    }

    /// Contagem para a barra: o timer rodando que termina primeiro; sem timer, o cronômetro rodando.
    public func barText(at now: Date) -> String? {
        if let soonest = timers.filter(\.isRunning).map({ $0.remaining(at: now) }).min() {
            return DurationText.countdown(soonest)
        }
        return stopwatch.isRunning ? DurationText.elapsed(stopwatch.elapsed(at: now)) : nil
    }

    /// Quando o texto da barra muda de novo. A contagem vira o segundo no ritmo dela,
    /// não no do relógio de parede; sem isto a barra fica até um segundo atrás do painel.
    public func nextBarChange(after now: Date) -> Date? {
        let untilChange: TimeInterval
        if let soonest = timers.filter(\.isRunning).map({ $0.remaining(at: now) }).min() {
            let fraction = soonest - soonest.rounded(.down)
            untilChange = fraction > 0 ? fraction : 1
        } else if stopwatch.isRunning {
            let elapsed = stopwatch.elapsed(at: now)
            untilChange = 1 - (elapsed - elapsed.rounded(.down))
        } else {
            return nil
        }
        return now.addingTimeInterval(untilChange)
    }

    public mutating func startTimer(duration: TimeInterval, label: String, sound: String, at now: Date) {
        guard duration > 0 else { return }
        timers.append(CountdownTimer(label: label, duration: duration, sound: sound, startedAt: now))
        let recent = Recent(duration: duration, label: label, sound: sound)
        recents.removeAll { $0.id == recent.id }
        recents.insert(recent, at: 0)
        recents = Array(recents.prefix(Self.maxRecents))
    }

    public mutating func snooze(alarm id: UUID, at now: Date) {
        guard let index = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[index].snooze(at: now)
    }

    /// Tira da lista os timers que terminaram e marca os alarmes cuja hora caiu em `(last, now]`.
    /// Devolve o que deve tocar agora.
    public mutating func collectDue(after last: Date, upTo now: Date, calendar: Calendar) -> [Ring] {
        var rings: [Ring] = []
        for timer in timers where timer.isDue(at: now) {
            rings.append(Ring(
                id: UUID(), title: timer.label.isEmpty ? "Timer" : timer.label, sound: timer.sound,
                alarmID: nil, timer: timer))
        }
        timers.removeAll { $0.isDue(at: now) }

        for index in alarms.indices {
            guard let fire = alarms[index].nextFire(after: last, calendar: calendar), fire <= now else { continue }
            let alarm = alarms[index]
            if now.timeIntervalSince(fire) <= Self.alarmTolerance {
                rings.append(Ring(
                    id: UUID(), title: alarm.label.isEmpty ? "Alarme" : alarm.label, sound: alarm.sound,
                    alarmID: alarm.id, timer: nil))
            }
            alarms[index].didFire()
        }
        return rings
    }
}
