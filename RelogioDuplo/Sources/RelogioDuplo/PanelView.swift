import RelogioDuploCore
import SwiftUI

enum PanelTab: String, CaseIterable, Identifiable {
    case calendar = "Calendário"
    case timers = "Timers"
    case stopwatch = "Cronômetro"
    case alarms = "Alarmes"

    var id: String { rawValue }
}

/// Painel do clique esquerdo: abas no topo e o conteúdo da aba, sempre do mesmo tamanho.
struct PanelView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(PanelTab.allCases) { tab in
                    Button { model.tab = tab } label: {
                        Text(tab.rawValue)
                            .font(.caption)
                            .fontWeight(model.tab == tab ? .semibold : .regular)
                            .foregroundStyle(model.tab == tab ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background {
                                if model.tab == tab { Capsule().fill(Color.primary.opacity(0.12)) }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .accessibilityLabel(tab.rawValue)
                    .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
                }
            }
            Group {
                switch model.tab {
                case .calendar: CalendarView(today: model.now, redSunday: model.settings.redSunday)
                case .timers: TimersView(model: model)
                case .stopwatch: StopwatchView(model: model)
                case .alarms: AlarmsView(model: model)
                }
            }
            .frame(width: 248, height: 226, alignment: .top)
        }
        .padding(12)
        .fixedSize()
    }
}

/// Botão redondo pequeno das listas (pausar, apagar, iniciar).
struct IconButton: View {
    let symbol: String
    let label: String
    var tint: Color = .primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(label)
    }
}

/// Menu para escolher o som; toca uma amostra ao escolher.
struct SoundMenu: View {
    let sounds: [String]
    @Binding var selection: String

    var body: some View {
        Menu {
            ForEach(sounds, id: \.self) { name in
                Button {
                    selection = name
                    NSSound(named: NSSound.Name(name))?.play()
                } label: {
                    if name == selection { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            Label(selection, systemImage: "speaker.wave.2")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .focusable(false)
        .accessibilityLabel("Som")
    }
}
