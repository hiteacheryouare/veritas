import Foundation
import VeritasCore

/// What every account and category shows beside its name (R-ACC), as the core
/// resolved it. The core picks emoji, then logo, then image, then initials,
/// and suggests a category's emoji from its name; this only looks them up.
public struct IdentityDirectory: Equatable, Sendable {
	public private(set) var accounts: [String: AccountIdentityView]
	public private(set) var categories: [String: CategoryEmojiView]

	public static let empty = IdentityDirectory(accounts: [], categories: [])

	public init(accounts: [AccountIdentityView], categories: [CategoryEmojiView]) {
		self.accounts = Dictionary(accounts.map { ($0.accountId, $0) }, uniquingKeysWith: { _, last in last })
		self.categories = Dictionary(categories.map { ($0.categoryId, $0) }, uniquingKeysWith: { _, last in last })
	}

	/// An account the directory doesn't have yet, such as one just created,
	/// shows the core's initials for its name.
	public func shown(forAccount id: String, name: String) -> AccountIdentityShown {
		if let view = accounts[id] { return view.shown }
		return .monogram(initials: (try? accountMonogram(name: name)) ?? "?")
	}

	public func isChosen(account id: String) -> Bool {
		accounts[id]?.chosen ?? false
	}

	public func emoji(forCategory id: String) -> String? {
		categories[id]?.emoji
	}

	public func categorySource(_ id: String) -> CategoryEmojiSource? {
		categories[id]?.source
	}
}
