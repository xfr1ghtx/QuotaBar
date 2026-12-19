import Foundation

public enum BillingEstimate {
    /// Next monthly charge: from the user-entered last payment if present, otherwise from the
    /// subscription creation date (known for Claude only).
    public static func next(
        subscriptionStart: Date?,
        lastPayment: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> BillingDate? {
        if let lastPayment {
            return BillingDate(
                date: nextMonthlyCharge(anchor: lastPayment, now: now, calendar: calendar),
                basis: .lastPayment(lastPayment)
            )
        }
        if let subscriptionStart {
            return BillingDate(
                date: nextMonthlyCharge(anchor: subscriptionStart, now: now, calendar: calendar),
                basis: .subscriptionStart(subscriptionStart)
            )
        }
        return nil
    }

    /// First day `anchor + N months` (N ≥ 1) that is today or later. Months are always added to the
    /// original anchor, so a 31st anchor gives Feb 28 and then Mar 31 rather than drifting to the 28th.
    public static func nextMonthlyCharge(anchor: Date, now: Date, calendar: Calendar = .current) -> Date {
        let anchorDay = calendar.startOfDay(for: anchor)
        let today = calendar.startOfDay(for: now)
        func charge(_ months: Int) -> Date {
            calendar.date(byAdding: .month, value: months, to: anchorDay) ?? anchorDay
        }

        var months = max(1, calendar.dateComponents([.month], from: anchorDay, to: today).month ?? 1)
        while months > 1, charge(months - 1) >= today { months -= 1 }
        while charge(months) < today { months += 1 }
        return charge(months)
    }

    /// The charge one month before `next`: a sensible default for "date of last payment".
    public static func previousMonthlyCharge(before next: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .month, value: -1, to: next) ?? next
    }
}
