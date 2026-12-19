import AppKit
import QuotaCore
import SwiftUI

struct MenuContentView: View {
    let store: QuotaStore
    @State private var isCustomizing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.entries.isEmpty {
                Text(store.isRefreshing ? "Загрузка…" : "Не найдено ни одного каталога ~/.claude* или ~/.codex*")
                    .foregroundStyle(.secondary)
            } else if isCustomizing {
                AccountsEditor(store: store)
                Divider()
            } else {
                ForEach(store.entries) { entry in
                    AccountSection(entry: entry, store: store)
                    Divider()
                }
            }
            footer
        }
        .padding(14)
        .frame(width: 340)
        .onAppear { Task { await store.refresh() } }
        // The menu always opens with the quotas, not with the editor left open last time.
        .onDisappear { isCustomizing = false }
    }

    private var footer: some View {
        HStack {
            if isCustomizing {
                Button("Готово") { isCustomizing = false }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.small)
            } else if !store.entries.isEmpty {
                Button("Настроить") { isCustomizing = true }
                    .buttonStyle(.borderless)
                    .help("Названия и порядок аккаунтов")
            }
            Spacer()
            if store.isRefreshing {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Перечитать данные CLI")
            }
            Button("Выйти") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.borderless)
        }
    }
}

private struct AccountSection: View {
    let entry: QuotaStore.Entry
    let store: QuotaStore
    @State private var isEditingLastPayment = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    if let name = entry.name {
                        Text(name)
                            .font(.headline)
                            .lineLimit(1)
                        Text(entry.serviceTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    } else {
                        Text(entry.serviceTitle).font(.headline)
                    }
                    Spacer()
                    Text(entry.account.displayPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                if let email = entry.email {
                    Text(email).font(.caption).foregroundStyle(.secondary)
                }
                if let recordedAt = entry.recordedAt, !entry.windows.isEmpty {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Label(QuotaText.recordedAt(recordedAt, now: context.date), systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .help("Когда CLI последний раз сообщил лимиты. Расход в вебе, на телефоне или на другом компьютере появится после следующего запуска CLI.")
                }
            }

            ForEach(entry.windows) { WindowRow(window: $0) }

            if let error = entry.error {
                ErrorRow(error: error, account: entry.account)
            } else if !entry.isLoaded {
                ProgressView().controlSize(.small)
            }

            if isEditingLastPayment {
                LastPaymentEditor(
                    initialDate: entry.lastPayment
                        ?? entry.billing.map { BillingEstimate.previousMonthlyCharge(before: $0.date) }
                        ?? Date(),
                    canReset: entry.lastPayment != nil,
                    onSave: { date in
                        store.setLastPayment(date, forEntry: entry.id)
                        isEditingLastPayment = false
                    },
                    onReset: {
                        store.setLastPayment(nil, forEntry: entry.id)
                        isEditingLastPayment = false
                    },
                    onCancel: { isEditingLastPayment = false }
                )
            } else {
                BillingRow(billing: entry.billing) { isEditingLastPayment = true }
            }
        }
    }
}

/// Names and order of the accounts; replaces the quota sections while the user customizes the menu.
private struct AccountsEditor: View {
    let store: QuotaStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Названия и порядок").font(.headline)
            ForEach(Array(store.entries.enumerated()), id: \.element.id) { index, entry in
                AccountEditorRow(
                    entry: entry,
                    canMoveUp: index > 0,
                    canMoveDown: index < store.entries.count - 1,
                    store: store
                )
            }
            Text("Пустое название — в заголовке будет имя сервиса.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct AccountEditorRow: View {
    let entry: QuotaStore.Entry
    let canMoveUp: Bool
    let canMoveDown: Bool
    let store: QuotaStore
    /// Kept as typed (with spaces in progress); the store saves the trimmed value.
    @State private var name: String

    init(entry: QuotaStore.Entry, canMoveUp: Bool, canMoveDown: Bool, store: QuotaStore) {
        self.entry = entry
        self.canMoveUp = canMoveUp
        self.canMoveDown = canMoveDown
        self.store = store
        _name = State(initialValue: entry.name ?? "")
    }

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                TextField(entry.account.provider.displayName, text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: name) { store.setName(name, forEntry: entry.id) }
                Group {
                    Text("\(entry.serviceTitle) · \(entry.account.displayPath)")
                    if let email = entry.email {
                        Text(email)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            Button { move(by: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(!canMoveUp)
                .help("Выше")
            Button { move(by: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(!canMoveDown)
                .help("Ниже")
        }
        .buttonStyle(.borderless)
    }

    private func move(by offset: Int) {
        withAnimation { store.moveEntry(entry.id, by: offset) }
    }
}

private extension QuotaStore.Entry {
    /// "Claude", "Codex · Pro".
    var serviceTitle: String {
        [account.provider.displayName, plan].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct BillingRow: View {
    let billing: BillingDate?
    let onEdit: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "creditcard")
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                if let billing {
                    Text(QuotaText.billingTitle(billing)).font(.subheadline)
                    Text(QuotaText.billingBasis(billing.basis))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Дата списания неизвестна").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let billing {
                TimelineView(.periodic(from: .now, by: 60 * 60)) { context in
                    Text(QuotaText.daysUntil(billing.date, now: context.date))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Button(action: onEdit) {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help("Указать дату последней оплаты")
        }
    }
}

private struct LastPaymentEditor: View {
    @State private var date: Date
    let canReset: Bool
    let onSave: (Date) -> Void
    let onReset: () -> Void
    let onCancel: () -> Void

    init(
        initialDate: Date,
        canReset: Bool,
        onSave: @escaping (Date) -> Void,
        onReset: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        _date = State(initialValue: min(initialDate, Date()))
        self.canReset = canReset
        self.onSave = onSave
        self.onReset = onReset
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Дата последней оплаты").font(.subheadline.weight(.semibold))
            DatePicker("", selection: $date, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            Text("Следующее списание: \(QuotaText.shortDate(BillingEstimate.nextMonthlyCharge(anchor: date, now: Date())))")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                if canReset {
                    Button("Сбросить", action: onReset)
                        .help("Забыть введённую дату оплаты")
                }
                Spacer()
                Button("Отмена", action: onCancel)
                Button("Сохранить") { onSave(date) }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
    }
}

private struct WindowRow: View {
    let window: QuotaWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.title).font(.subheadline)
                Spacer()
                Text("осталось \(Int(window.remainingPercent.rounded()))%")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(color)
            }
            ProgressView(value: window.remainingPercent, total: 100)
                .progressViewStyle(.linear)
                .tint(color)
            if let resetsAt = window.resetsAt {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(QuotaText.reset(at: resetsAt, now: context.date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var color: Color {
        switch window.remainingPercent {
        case 50...: .green
        case 20..<50: .orange
        default: .red
        }
    }
}

private struct ErrorRow: View {
    let error: QuotaError
    let account: Account

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(QuotaText.message(for: error), systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            if let command = QuotaText.command(for: error, account: account) {
                Text(command)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }
}
