#if DEBUG
import Foundation
import VeritasCore
import VeritasKit

/// Account pictures and category emoji for the stub, kept in memory. The
/// monogram and the suggestion come from the real core's free functions.
final class StubIdentity: @unchecked Sendable {
	private let lock = NSLock()
	private var accountPicks: [String: AccountIdentityPick] = [:]
	private var categoryPicks: [String: CategoryEmojiPick] = [:]

	func accounts(_ names: [(id: String, name: String)]) -> [AccountIdentityView] {
		lock.withLock {
			names.map { account in
				switch accountPicks[account.id] ?? AccountIdentityPick.monogram {
				case .emoji(let emoji): AccountIdentityView(accountId: account.id, shown: .emoji(emoji: emoji), chosen: true)
				case .logo(let id): AccountIdentityView(accountId: account.id, shown: .logo(logoId: id), chosen: true)
				case .image(let png): AccountIdentityView(accountId: account.id, shown: .image(png: png), chosen: true)
				case .monogram:
					AccountIdentityView(accountId: account.id, shown: .monogram(initials: (try? accountMonogram(name: account.name)) ?? "?"), chosen: false)
				}
			}
		}
	}

	func categories(_ names: [(id: String, name: String)]) -> [CategoryEmojiView] {
		lock.withLock {
			names.map { category in
				let suggestion = (try? suggestedCategoryEmoji(name: category.name)) ?? nil
				switch categoryPicks[category.id] ?? CategoryEmojiPick.suggested {
				case .emoji(let emoji): return CategoryEmojiView(categoryId: category.id, emoji: emoji, source: .chosen)
				case .none: return CategoryEmojiView(categoryId: category.id, emoji: nil, source: .cleared)
				case .suggested:
					return CategoryEmojiView(categoryId: category.id, emoji: suggestion, source: suggestion == nil ? .unmatched : .suggested)
				}
			}
		}
	}

	/// Handles the two picture commands and says whether it did.
	func perform(_ command: Command) throws -> Bool {
		switch command {
		case .setAccountIdentity(let id, let pick):
			switch pick {
			case .emoji(let emoji) where emoji.isEmpty:
				throw FfiError.Invalid(message: "Choose one emoji.")
			case .logo(let logo) where !((try? searchBankLogosByName(query: "")) ?? []).contains(where: { $0.id == logo }):
				throw FfiError.Invalid(message: "That logo isn't one Veritas has.")
			default: break
			}
			lock.withLock { accountPicks[id] = pick }
			return true
		case .setCategoryEmoji(let id, let pick):
			if case .emoji(let emoji) = pick, emoji.isEmpty { throw FfiError.Invalid(message: "Choose one emoji.") }
			lock.withLock { categoryPicks[id] = pick }
			return true
		default:
			return false
		}
	}
}
#endif
