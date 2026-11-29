import AppKit
import Observation
import RelogioDuploCore

@MainActor
@Observable
final class AppModel {
    private(set) var now = Date()
    private(set) var settings: Settings
    private(set) var tools: ClockTools
    /// Aba aberta no painel; vale enquanto o app roda.
    var tab = PanelTab.calendar
    /// Sons do sistema que timers e alarmes podem tocar.
    let sounds: [String] = ((try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? [])
        .filter { $0.hasSuffix(".aiff") }.map { String($0.dropLast(5)) }.sorted()
    let cities = CityCatalog.all(locale: .current)

    /// Chamado a cada virada de minuto (ou de segundo) e a cada mudança de ajustes.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Chamado quando um timer termina ou um alarme chega na hora.
    @ObservationIgnored var onRing: (([Ring]) -> Void)?
    /// Até quando timers e alarmes já foram conferidos.
    @ObservationIgnored private var lastCheck = Date()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = Settings.decode(defaults.string(forKey: "settings"), systemZone: .current)
        tools = ClockTools.decode(defaults.string(forKey: "tools"))
        SystemClock.sync(compact: settings.compactSystemClock, defaults: defaults)
        schedule()
        // Timers que terminaram com o app fechado tocam assim que alguém estiver ouvindo.
        Task { @MainActor [weak self] in self?.refresh() }
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // O modelo vive enquanto o app vive, então os observadores nunca são removidos.
        let center = NotificationCenter.default
        for name: Notification.Name in [.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            center.addObserver(forName: name, object: nil, queue: .main, using: refresh)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: refresh)
    }

    var pieces: [MenuBarText.Piece] {
        MenuBarText.pieces(now: now, systemCalendar: .autoupdatingCurrent, settings: settings, extra: tools.barText(at: now))
    }

    var plainText: String {
        MenuBarText.plain(now: now, systemCalendar: .autoupdatingCurrent, settings: settings, extra: tools.barText(at: now))
    }

    func cityName(for clock: Clock) -> String {
        cities.first { $0.zoneID == clock.zoneID }?.name ?? CityCatalog.name(for: clock.zoneID, locale: .current)
    }

    // MARK: Ajustes

    func update(_ change: (inout Settings) -> Void) {
        var copy = settings
        change(&copy)
        copy = copy.normalized(systemZone: .current)
        guard copy != settings else { return }
        settings = copy
        defaults.set(copy.encoded(), forKey: "settings")
        SystemClock.sync(compact: copy.compactSystemClock, defaults: defaults)
        // Reagenda: ligar ou desligar os segundos muda o passo do relógio.
        refresh()
    }

    func addClock() {
        update { $0.clocks.append(Settings.defaultClock(systemZone: .current)) }
    }

    func removeClock(_ id: UUID) {
        update { settings in
            guard settings.clocks.count > 1 else { return }
            settings.clocks.removeAll { $0.id == id }
        }
    }

    func moveClock(_ id: UUID, by offset: Int) {
        update { settings in
            guard let index = settings.clocks.firstIndex(where: { $0.id == id }) else { return }
            let target = index + offset
            guard settings.clocks.indices.contains(target) else { return }
            settings.clocks.swapAt(index, target)
        }
    }

    func setCity(_ city: City, for id: UUID) {
        update { settings in
            guard let index = settings.clocks.firstIndex(where: { $0.id == id }) else { return }
            settings.clocks[index].zoneID = city.zoneID
            settings.clocks[index].label = CityCatalog.suggestedLabel(for: city.name)
        }
    }

    func setLabel(_ raw: String, for id: UUID) {
        update { settings in
            guard let index = settings.clocks.firstIndex(where: { $0.id == id }) else { return }
            settings.clocks[index].label = raw
        }
    }

    // MARK: Timers, cronômetro e alarmes

    func updateTools(_ change: (inout ClockTools) -> Void) {
        var copy = tools
        change(&copy)
        guard copy != tools else { return }
        tools = copy
        defaults.set(copy.encoded(), forKey: "tools")
        refresh()
    }

    func startTimer(duration: TimeInterval, label: String, sound: String) {
        updateTools { $0.startTimer(duration: duration, label: label, sound: sound, at: Date()) }
    }

    private func ringWhatIsDue() {
        var copy = tools
        let rings = copy.collectDue(after: lastCheck, upTo: now, calendar: .autoupdatingCurrent)
        lastCheck = now
        if copy != tools {
            tools = copy
            defaults.set(copy.encoded(), forKey: "tools")
        }
        if !rings.isEmpty { onRing?(rings) }
    }

    // MARK: Relógio

    func refresh() {
        now = Date()
        ringWhatIsDue()
        schedule()
        onChange?()
    }

    private func schedule() {
        timer?.invalidate()
        let now = Date()
        var fire = MinuteTicker.nextFire(after: now, everySecond: settings.showsSeconds)
        // Folga mínima para o arredondamento cair do lado certo da virada.
        if let change = tools.nextBarChange(after: now)?.addingTimeInterval(0.004) { fire = min(fire, change) }
        let next = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}
