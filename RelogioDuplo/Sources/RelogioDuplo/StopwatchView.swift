import RelogioDuploCore
import SwiftUI

struct StopwatchView: View {
    let model: AppModel

    private var watch: Stopwatch { model.tools.stopwatch }

    var body: some View {
        // Com o cronômetro rodando, a tela redesenha a cada quadro para os centésimos andarem.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !watch.isRunning)) { context in
            let now = watch.isRunning ? context.date : model.now
            VStack(spacing: 8) {
                Text(DurationText.stopwatch(watch.elapsed(at: now)))
                    .font(.system(size: 38, weight: .thin)).monospacedDigit()
                    .padding(.top, 4)
                HStack {
                    if watch.isRunning {
                        Button("Volta") { model.updateTools { $0.stopwatch.lap(at: Date()) } }
                    } else {
                        Button("Zerar") { model.updateTools { $0.stopwatch.reset() } }
                            .disabled(watch.elapsed(at: now) == 0)
                    }
                    Spacer()
                    if watch.isRunning {
                        Button("Parar") { model.updateTools { $0.stopwatch.stop(at: Date()) } }.tint(.red)
                    } else {
                        Button("Iniciar") { model.updateTools { $0.stopwatch.start(at: Date()) } }.tint(.green)
                    }
                }
                .buttonStyle(.bordered)
                .focusable(false)
                Divider()
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(watch.laps(at: now).reversed()) { lap in
                            HStack {
                                Text("Volta \(lap.number)")
                                Spacer()
                                Text(DurationText.stopwatch(lap.duration)).monospacedDigit()
                            }
                            .font(.callout)
                            .foregroundStyle(color(for: lap.number))
                        }
                    }
                }
            }
        }
    }

    private func color(for lap: Int) -> Color {
        if lap == watch.fastestLap { return .green }
        if lap == watch.slowestLap { return .red }
        return .primary
    }
}
