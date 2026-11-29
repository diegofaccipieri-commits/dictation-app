import AppKit
import Observation
import RelogioDuploCore
import SwiftUI

/// Aviso de timer terminado ou alarme na hora: som em repetição e uma janela flutuante
/// no topo da tela, até a pessoa parar, adiar (alarme) ou repetir (timer).
@MainActor
final class RingController {
    /// Depois disto o som para sozinho; a janela continua até alguém dispensar.
    private static let maxSoundSeconds: TimeInterval = 600

    private let model: AppModel
    var isRinging: Bool { !state.rings.isEmpty }

    /// Para tudo de uma vez: é o que o clique no relógio da barra faz enquanto algo toca.
    func stopAll() {
        state.rings.removeAll()
        update()
    }

    /// O aviso aparece na tela onde o mouse está: com mais de um monitor, é onde a pessoa está olhando.
    private var screen: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
    }
    private let state = RingState()
    private var window: NSPanel?
    private var sound: NSSound?
    private var silenceTimer: Timer?

    init(model: AppModel) {
        self.model = model
    }

    func add(_ rings: [Ring]) {
        state.rings.append(contentsOf: rings)
        update()
    }

    private func dismiss(_ ring: Ring) {
        // Saiu o aviso que estava tocando: o som passa a ser o do próximo da fila.
        if state.rings.first?.id == ring.id { stopSound() }
        state.rings.removeAll { $0.id == ring.id }
        update()
    }

    private func snooze(_ ring: Ring) {
        if let id = ring.alarmID { model.updateTools { $0.snooze(alarm: id, at: Date()) } }
        dismiss(ring)
    }

    private func repeatTimer(_ ring: Ring) {
        if let timer = ring.timer { model.startTimer(duration: timer.duration, label: timer.label, sound: timer.sound) }
        dismiss(ring)
    }

    private func update() {
        guard let first = state.rings.first else {
            stopSound()
            window?.orderOut(nil)
            window = nil
            return
        }
        if sound == nil { startSound(first.sound) }
        showWindow()
    }

    // MARK: Som

    private func startSound(_ name: String) {
        // Som que não existe mais no sistema: cai no aviso padrão, para nunca ficar mudo.
        guard let sound = NSSound(named: NSSound.Name(name)) ?? NSSound(named: NSSound.Name("Glass")) else {
            NSSound.beep()
            return
        }
        sound.loops = true
        sound.play()
        self.sound = sound
        let timer = Timer(timeInterval: Self.maxSoundSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.stopSound() }
        }
        RunLoop.main.add(timer, forMode: .common)
        silenceTimer = timer
    }

    private func stopSound() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        sound?.stop()
        sound = nil
    }

    // MARK: Janela

    private func showWindow() {
        let view = RingView(
            state: state,
            onStop: { [weak self] in self?.dismiss($0) },
            onSnooze: { [weak self] in self?.snooze($0) },
            onRepeat: { [weak self] in self?.repeatTimer($0) })
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize

        let panel = window ?? {
            let panel = NSPanel(
                contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return panel
        }()
        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true
        hosting.frame = background.bounds
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background

        let screen = self.screen?.visibleFrame ?? .zero
        panel.setFrame(
            NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 10, width: size.width, height: size.height),
            display: true)
        panel.orderFrontRegardless()
        window = panel
    }
}

@MainActor
@Observable
private final class RingState {
    var rings: [Ring] = []
}

private struct RingView: View {
    let state: RingState
    let onStop: (Ring) -> Void
    let onSnooze: (Ring) -> Void
    let onRepeat: (Ring) -> Void

    var body: some View {
        VStack(spacing: 10) {
            ForEach(state.rings) { ring in
                HStack(spacing: 10) {
                    Image(systemName: ring.isAlarm ? "alarm.fill" : "timer")
                        .font(.title2).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(ring.title).font(.headline).lineLimit(1)
                        Text(ring.isAlarm ? "Alarme" : "Timer terminou").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 16)
                    if ring.isAlarm {
                        Button("Soneca") { onSnooze(ring) }
                    } else {
                        Button("Repetir") { onRepeat(ring) }
                    }
                    Button("Parar") { onStop(ring) }.buttonStyle(.borderedProminent)
                }
            }
        }
        .focusable(false)
        .padding(14)
        .frame(minWidth: 320)
        .fixedSize()
    }
}
