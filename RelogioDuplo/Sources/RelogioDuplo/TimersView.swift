import RelogioDuploCore
import SwiftUI

struct TimersView: View {
    @Bindable var model: AppModel
    @State private var isCreating = false
    @AppStorage("timerSound") private var sound = "Glass"

    private static let presets = [1, 5, 10, 15, 30]

    var body: some View {
        if isCreating {
            NewTimerForm(model: model, sound: $sound) { isCreating = false }
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.tools.timers) { timer in
                        TimerRow(timer: timer, now: model.now, model: model)
                    }
                    if model.tools.timers.isEmpty && model.tools.recents.isEmpty {
                        Text("Nenhum timer").foregroundStyle(.secondary).padding(.top, 40)
                    }
                    if !model.tools.recents.isEmpty {
                        Text("Recentes").font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
                        ForEach(model.tools.recents) { recent in
                            HStack {
                                Text(DurationText.countdown(recent.duration)).monospacedDigit()
                                Text(recent.label).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                IconButton(symbol: "play.fill", label: "Iniciar", tint: .green) {
                                    model.startTimer(duration: recent.duration, label: recent.label, sound: recent.sound)
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: 4) {
                ForEach(Self.presets, id: \.self) { minutes in
                    Button {
                        model.startTimer(duration: Double(minutes * 60), label: "", sound: sound)
                    } label: {
                        Text("\(minutes)")
                            .font(.callout).monospacedDigit()
                            .frame(width: 30, height: 22)
                            .background(Capsule().fill(Color.primary.opacity(0.1)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .accessibilityLabel("Iniciar timer de \(minutes) min")
                }
                Text("min").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                IconButton(symbol: "plus", label: "Timer personalizado") { isCreating = true }
            }
        }
    }
}

private struct TimerRow: View {
    let timer: CountdownTimer
    let now: Date
    let model: AppModel

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(DurationText.countdown(timer.remaining(at: now)))
                    .font(.system(size: 22, weight: .light)).monospacedDigit()
                    .foregroundStyle(timer.isRunning ? .primary : .secondary)
                if !timer.label.isEmpty {
                    Text(timer.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            IconButton(
                symbol: timer.isRunning ? "pause.fill" : "play.fill",
                label: timer.isRunning ? "Pausar" : "Continuar",
                tint: timer.isRunning ? .orange : .green
            ) {
                model.updateTools { tools in
                    guard let index = tools.timers.firstIndex(where: { $0.id == timer.id }) else { return }
                    if tools.timers[index].isRunning { tools.timers[index].pause(at: Date()) } else { tools.timers[index].resume(at: Date()) }
                }
            }
            IconButton(symbol: "xmark", label: "Apagar") {
                model.updateTools { $0.timers.removeAll { $0.id == timer.id } }
            }
        }
    }
}

private struct NewTimerForm: View {
    let model: AppModel
    @Binding var sound: String
    let close: () -> Void
    @State private var hours = 0
    @State private var minutes = 5
    @State private var seconds = 0
    @State private var label = ""

    private var duration: TimeInterval {
        Double(hours * 3600 + minutes * 60 + seconds)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Novo timer").font(.headline)
            HStack(spacing: 2) {
                WheelPicker(value: $hours, count: 24, name: "Horas"); unit("h")
                WheelPicker(value: $minutes, count: 60, name: "Minutos"); unit("min")
                WheelPicker(value: $seconds, count: 60, name: "Segundos"); unit("s")
            }
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08))
                    .frame(height: WheelPicker.rowHeight + 4)
            )
            TextField("Nome (opcional)", text: $label)
                .textFieldStyle(.roundedBorder)
            HStack { Text("Ao terminar"); Spacer(); SoundMenu(sounds: model.sounds, selection: $sound) }
            Spacer()
            HStack {
                Button("Cancelar", action: close).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Iniciar") {
                    model.startTimer(duration: duration, label: label.trimmingCharacters(in: .whitespaces), sound: sound)
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(duration <= 0)
            }
            .focusable(false)
        }
    }

    private func unit(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
    }
}
