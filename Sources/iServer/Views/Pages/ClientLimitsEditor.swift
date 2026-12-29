import SwiftUI

/// Own the draft for one editing session. A refresh must not change the
/// original limits or trigger a table sort on each keystroke.
struct ClientLimitsEditor: View {
    @Environment(AppModel.self) private var model
    let client: Client
    let working: Bool
    @Binding var editing: Bool
    let onSave: (ClientChanges) -> Void
    @FocusState private var quotaFocused: Bool
    @State private var form: ClientLimits
    @State private var original: ClientLimits

    init(client: Client, working: Bool, editing: Binding<Bool>, onSave: @escaping (ClientChanges) -> Void) {
        self.client = client
        self.working = working
        self._editing = editing
        self.onSave = onSave
        let initial = ClientLimits(client)
        self._form = State(initialValue: initial)
        self._original = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("配额")
                        .font(Theme.label)
                        .foregroundStyle(Theme.secondaryText)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            TextField("配额", value: $form.quotaGB, format: .number.precision(.fractionLength(0...2)), prompt: Text(""))
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()
                                .focused($quotaFocused)
                                .frame(width: 96)
                                .disabled(form.unlimited)
                                .multilineTextAlignment(.trailing)
                            Text("GB")
                                .font(Theme.ui(12.5))
                                .foregroundStyle(Theme.secondaryText)
                            Toggle("不限", isOn: $form.unlimited)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                                .font(Theme.ui(12.5))
                                .padding(.leading, 4)
                        }
                        if form.quotaBytes == nil {
                            Text("请输入大于 0 且不超过 1,000,000 GB 的配额。")
                                .font(.caption)
                                .foregroundStyle(Theme.pillDangerText)
                        }
                        HStack(spacing: 6) {
                            ForEach([50.0, 100.0, 200.0, 500.0], id: \.self) { gb in
                                presetChip(
                                    "\(Int(gb))G",
                                    active: !form.unlimited && abs(form.quotaGB - gb) < 0.01
                                ) {
                                    form.unlimited = false
                                    form.quotaGB = gb
                                }
                            }
                        }
                    }
                }
                GridRow {
                    Text("到期")
                        .font(Theme.label)
                        .foregroundStyle(Theme.secondaryText)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            DatePicker("到期日", selection: $form.expiry, displayedComponents: .date)
                                .labelsHidden()
                                .datePickerStyle(.field)
                                .disabled(form.neverExpires)
                            Toggle("永不过期", isOn: $form.neverExpires)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                                .font(Theme.ui(12.5))
                                .padding(.leading, 4)
                        }
                        HStack(spacing: 6) {
                            presetChip("+7天", active: false) { form.extend(days: 7, from: client) }
                            presetChip("+30天", active: false) { form.extend(days: 30, from: client) }
                            presetChip("+90天", active: false) { form.extend(days: 90, from: client) }
                            presetChip("+1年", active: false) { form.extend(days: 365, from: client) }
                        }
                    }
                }
            }
            if let days = client.delayedStartDays {
                Text("当前设置为「首次使用后 \(days) 天到期」。只改配额会保留此设置。")
                    .font(Theme.ui(11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { editing = false }
                let changes = form.changes(from: original)
                Button("保存…") {
                    if let changes, !changes.isEmpty { onSave(changes) }
                }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(changes?.isEmpty != false)
            }
        }
        .padding(14)
        .insetSurface()
        .disabled(working)
        .onChange(of: quotaFocused) { _, focused in model.quotaFieldFocused = focused }
        .onDisappear { model.quotaFieldFocused = false }
    }

    private func presetChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(active)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
