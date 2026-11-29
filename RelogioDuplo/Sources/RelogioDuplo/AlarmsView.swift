import RelogioDuploCore
import SwiftUI

struct AlarmsView: View {
    @Bindable var model: AppModel
    @State private var editing: Alarm?

    private var calendar: Calendar { .autoupdatingCurrent }

    var body: some View {
        if let alarm = editing {
            AlarmForm(
                model: model, alarm: alarm,
                isNew: !model.tools.alarms.contains { $0.id == alarm.id }
            ) { editing = nil }
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 6) {
                    if model.tools.alarms.isEmpty {
                        Text("Nenhum alarme").foregroundStyle(.secondary).padding(.top, 40)
                    }
                    ForEach(model.tools.alarms) { alarm in
                        HStack {
                            Button { editing = alarm } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(alarm.timeText(uses24Hour: model.settings.uses24Hour))
                                        .font(.system(size: 22, weight: .light)).monospacedDigit()
                                    Text(subtitle(alarm)).font(.caption).lineLimit(1)
                                }
                                .foregroundStyle(alarm.isEnabled ? .primary : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .focusable(false)
                            .accessibilityHint("Editar alarme")
                            Toggle("Ligado", isOn: Binding(
                                get: { alarm.isEnabled },
                                set: { on in
                                    model.updateTools { tools in
                                        guard let index = tools.alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
                                        tools.alarms[index].setEnabled(on)
                                    }
                                }
                            ))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small).focusable(false)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("Só toca com o Mac acordado").font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                IconButton(symbol: "plus", label: "Novo alarme") {
                    let parts = calendar.dateComponents([.hour, .minute], from: Date())
                    editing = Alarm(hour: parts.hour ?? 7, minute: parts.minute ?? 0, label: "")
                }
            }
        }
    }

    private func subtitle(_ alarm: Alarm) -> String {
        [alarm.label, alarm.repeatSummary(calendar: calendar)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct AlarmForm: View {
    let model: AppModel
    @State var alarm: Alarm
    let isNew: Bool
    let close: () -> Void

    private var calendar: Calendar { .autoupdatingCurrent }

    private var time: Binding<Date> {
        Binding(
            get: { calendar.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: Date()) ?? Date() },
            set: { date in
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                alarm.hour = parts.hour ?? alarm.hour
                alarm.minute = parts.minute ?? alarm.minute
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isNew ? "Novo alarme" : "Editar alarme").font(.headline)
                Spacer()
                DatePicker("Hora", selection: time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.stepperField).labelsHidden()
            }
            TextField("Nome (opcional)", text: $alarm.label)
                .textFieldStyle(.roundedBorder)
            VStack(alignment: .leading, spacing: 4) {
                Text("Repetir").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(Alarm.orderedWeekdays(calendar: calendar), id: \.self) { day in
                        let isOn = alarm.weekdays.contains(day)
                        Button {
                            if isOn { alarm.weekdays.remove(day) } else { alarm.weekdays.insert(day) }
                        } label: {
                            Text(calendar.veryShortWeekdaySymbols[day - 1])
                                .font(.caption).fontWeight(.semibold)
                                .foregroundStyle(isOn ? Color.white : Color.primary)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(isOn ? Color.accentColor : Color.primary.opacity(0.1)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .accessibilityLabel(calendar.weekdaySymbols[day - 1])
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                Text(alarm.repeatSummary(calendar: calendar)).font(.caption2).foregroundStyle(.tertiary)
            }
            HStack { Text("Som"); Spacer(); SoundMenu(sounds: model.sounds, selection: $alarm.sound) }
            Spacer(minLength: 0)
            HStack {
                if !isNew {
                    Button("Apagar", role: .destructive) {
                        model.updateTools { $0.alarms.removeAll { $0.id == alarm.id } }
                        close()
                    }
                }
                Spacer()
                Button("Cancelar", action: close).keyboardShortcut(.cancelAction)
                Button("Salvar") {
                    var saved = alarm
                    saved.label = alarm.label.trimmingCharacters(in: .whitespaces)
                    // Salvar liga o alarme e cancela uma soneca antiga.
                    saved.setEnabled(true)
                    model.updateTools { tools in
                        if let index = tools.alarms.firstIndex(where: { $0.id == saved.id }) {
                            tools.alarms[index] = saved
                        } else {
                            tools.alarms.append(saved)
                        }
                        tools.alarms.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
                    }
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
            .focusable(false)
        }
    }
}
