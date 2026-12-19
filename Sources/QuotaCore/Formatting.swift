import Foundation

public enum QuotaText {
    public static func reset(at date: Date, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 { return "лимит уже обновился" }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 { return "сброс через \(minutes) мин" }
        if minutes < 24 * 60 { return "сброс через \(minutes / 60) ч \(minutes % 60) мин" }
        return "сброс \(formatted(date, template: "EEdMMMHHmm", timeZone: timeZone))"
    }

    /// "актуально на 21:05" for today, "актуально на 17 дек., 14:05" otherwise.
    public static func recordedAt(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let template = calendar.isDate(date, inSameDayAs: now) ? "HHmm" : "dMMMHHmm"
        return "актуально на \(formatted(date, template: template, timeZone: calendar.timeZone))"
    }

    /// "Списание ≈ 6 янв." (estimated from the subscription start) or "Списание 9 янв." (from a payment).
    public static func billingTitle(_ billing: BillingDate, timeZone: TimeZone = .current) -> String {
        let date = shortDate(billing.date, timeZone: timeZone)
        switch billing.basis {
        case .subscriptionStart: return "Списание ≈ \(date)"
        case .lastPayment: return "Списание \(date)"
        }
    }

    public static func billingBasis(_ basis: BillingDate.Basis, timeZone: TimeZone = .current) -> String {
        switch basis {
        case .subscriptionStart(let start): "оценка от даты оформления \(shortDate(start, timeZone: timeZone))"
        case .lastPayment(let payment): "раз в месяц от оплаты \(shortDate(payment, timeZone: timeZone))"
        }
    }

    public static func daysUntil(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)
        ).day ?? 0
        switch days {
        case ..<0: return "\(-days) дн. назад"
        case 0: return "сегодня"
        case 1: return "завтра"
        default: return "через \(days) дн."
        }
    }

    /// "23 дек."
    public static func shortDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        formatted(date, template: "dMMM", timeZone: timeZone)
    }

    public static func message(for error: QuotaError) -> String {
        switch error {
        case .notLoggedIn:
            "Нет сохранённого входа. Войдите в CLI:"
        case .statuslineNotConfigured:
            "Нет \(ClaudeStatusline.fileName). Его пишет statusline (см. README) после ответа в сессии Claude Code:"
        case .noUsageData:
            "Лимитов пока нет: они появятся после первого ответа в CLI:"
        case .invalidData(let description):
            description.prefix(1).uppercased() + description.dropFirst()
        }
    }

    /// Command that fixes the error, if the user has to run one.
    public static func command(for error: QuotaError, account: Account) -> String? {
        switch error {
        case .notLoggedIn:
            account.provider == .claude ? "\(account.cliCommand) auth login" : "\(account.cliCommand) login"
        case .noUsageData, .statuslineNotConfigured:
            account.cliCommand
        case .invalidData:
            nil
        }
    }

    private static func formatted(_ date: Date, template: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
