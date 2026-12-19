import Foundation

/// The order of accounts in the menu, as arranged by the user.
public enum AccountOrder {
    /// Accounts whose IDs are in `savedIDs` come first, in that order. The rest (accounts added since
    /// the order was saved) follow in their original order.
    public static func apply(_ savedIDs: [Account.ID], to accounts: [Account]) -> [Account] {
        let rank = Dictionary(savedIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return accounts.enumerated()
            .sorted { lhs, rhs in
                switch (rank[lhs.element.id], rank[rhs.element.id]) {
                case let (left?, right?): left < right
                case (.some, nil): true
                case (nil, .some): false
                case (nil, nil): lhs.offset < rhs.offset
                }
            }
            .map(\.element)
    }
}
