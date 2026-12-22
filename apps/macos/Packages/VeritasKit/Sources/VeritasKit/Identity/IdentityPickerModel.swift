import Foundation
import Observation
import VeritasCore

/// The picker behind an account's picture (R-ACC): an emoji, a bundled bank
/// logo found by name, an uploaded image, or the initials. Every choice is one
/// command, so it is one undo step, and the core checks what it is given.
@MainActor
@Observable
public final class AccountIdentityPickerModel {
	public enum Tab: String, CaseIterable, Sendable {
		case emoji, logo, image

		public var title: String {
			switch self {
			case .emoji: "Emoji"
			case .logo: "Bank logo"
			case .image: "Image"
			}
		}
	}

	public let accountID: String
	public var tab: Tab = .logo
	public var emojiText = ""
	public var query = "" {
		didSet { logos = Self.search(query) }
	}
	public private(set) var logos: [BankLogoView]
	public private(set) var problem: String?

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, accountID: String) {
		self.workspace = workspace
		self.accountID = accountID
		self.logos = Self.search("")
	}

	static func search(_ query: String) -> [BankLogoView] {
		(try? searchBankLogosByName(query: query)) ?? []
	}

	public var isReadOnly: Bool { workspace.readOnly != nil }

	public var hasChoice: Bool { workspace.identities.isChosen(account: accountID) }

	public func shown(name: String) -> AccountIdentityShown {
		workspace.identities.shown(forAccount: accountID, name: name)
	}

	@discardableResult
	public func chooseEmoji(_ emoji: String) async -> Bool {
		await set(.emoji(emoji: emoji.trimmingCharacters(in: .whitespacesAndNewlines)))
	}

	@discardableResult
	public func chooseLogo(_ id: String) async -> Bool {
		await set(.logo(logoId: id))
	}

	@discardableResult
	public func useInitials() async -> Bool {
		await set(.monogram)
	}

	/// Reads the file, resizes it to at most 128 by 128 and stores the PNG.
	/// The decoding runs off the main actor, and a file or image that is too
	/// large is refused before it is decoded.
	@discardableResult
	public func chooseImage(at file: URL) async -> Bool {
		let data: Data
		do {
			data = try await Task.detached(priority: .userInitiated) { try IdentityImage.png(fileAt: file) }.value
		} catch IdentityImage.Failure.fileTooLarge {
			problem = "That file is over 20 MB. Choose a smaller one."
			return false
		} catch IdentityImage.Failure.dimensionsTooLarge {
			problem = "That image is over 20,000 pixels on a side or 64 million pixels in all. Choose a smaller one."
			return false
		} catch IdentityImage.Failure.cannotShrink {
			problem = "We couldn't shrink that image enough to use it. Choose a smaller one."
			return false
		} catch {
			problem = "That file isn't an image we can read."
			return false
		}
		return await set(.image(png: data))
	}

	private func set(_ pick: AccountIdentityPick) async -> Bool {
		problem = nil
		return await workspace.perform(.setAccountIdentity(accountId: accountID, pick: pick)) { [weak self] message in
			self?.problem = message
		}
	}
}

/// A category's emoji: the one its name suggests, one the user picked, or
/// none at all.
@MainActor
@Observable
public final class CategoryEmojiModel {
	public let categoryID: String
	public var emojiText = ""
	public private(set) var problem: String?

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, categoryID: String) {
		self.workspace = workspace
		self.categoryID = categoryID
	}

	public var isReadOnly: Bool { workspace.readOnly != nil }
	public var current: String? { workspace.identities.emoji(forCategory: categoryID) }
	public var source: CategoryEmojiSource? { workspace.identities.categorySource(categoryID) }

	@discardableResult
	public func choose(_ emoji: String) async -> Bool {
		await set(.emoji(emoji: emoji.trimmingCharacters(in: .whitespacesAndNewlines)))
	}

	@discardableResult
	public func clear() async -> Bool { await set(.none) }

	@discardableResult
	public func useSuggestion() async -> Bool { await set(.suggested) }

	private func set(_ pick: CategoryEmojiPick) async -> Bool {
		problem = nil
		return await workspace.perform(.setCategoryEmoji(categoryId: categoryID, pick: pick)) { [weak self] message in
			self?.problem = message
		}
	}
}
