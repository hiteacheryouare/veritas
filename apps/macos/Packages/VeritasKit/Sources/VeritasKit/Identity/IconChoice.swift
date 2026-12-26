import Foundation
import Observation
import VeritasCore

/// What a tile draws: the name's first letter, a symbol or an emoji, or an uploaded picture.
public enum IconChoice: Hashable, Sendable {
	case letter
	case icon(String)
	case image(Data)

	var pick: BillIconPick {
		switch self {
		case .letter: .letter
		case .icon(let icon): .icon(icon: icon)
		case .image(let png): .image(png: png)
		}
	}
}

/// The icon picker over one tile. It holds the choice until the person saves it.
@MainActor
@Observable
public final class IconPickerModel {
	public enum Tab: String, CaseIterable, Sendable {
		case symbol, emoji, image
	}

	public static let recentEmojiKey = "bills.recentEmoji"
	static let recentLimit = 10

	public private(set) var choice: IconChoice
	public var tab: Tab
	public var query = ""
	public var emojiText: String {
		didSet { takeEmoji() }
	}
	public var problem: String?
	public private(set) var recentEmoji: [String]
	/// The picture being read. A later choice drops it.
	private var reading: UUID?
	public var isReading: Bool { reading != nil }
	@ObservationIgnored private let defaults: UserDefaults

	public init(_ choice: IconChoice, defaults: UserDefaults = AppPreferences.store) {
		self.choice = choice
		self.defaults = defaults
		recentEmoji = defaults.stringArray(forKey: Self.recentEmojiKey) ?? []
		switch choice {
		case .letter:
			tab = .symbol
			emojiText = ""
		case .icon(let icon):
			let emoji: String? = if case .emoji(let emoji) = GoalIcon(icon) { emoji } else { nil }
			tab = emoji == nil ? .symbol : .emoji
			emojiText = emoji ?? ""
		case .image:
			tab = .image
			emojiText = ""
		}
	}

	public func choose(_ choice: IconChoice) {
		reading = nil
		problem = nil
		self.choice = choice
		if case .icon(let icon) = choice, case .emoji(let emoji) = GoalIcon(icon) {
			if emojiText != emoji { emojiText = emoji }
		} else if !emojiText.isEmpty {
			emojiText = ""
		}
	}

	/// The field holds one emoji: typing another replaces it, and plain letters are dropped.
	private func takeEmoji() {
		guard let last = emojiText.last else { return }
		let one = !last.isASCII && last.unicodeScalars.contains(where: \.properties.isEmoji) ? String(last) : ""
		if one != emojiText {
			emojiText = one
		} else if choice != .icon(one) {
			reading = nil
			problem = nil
			choice = .icon(one)
		}
	}

	public func remember() {
		guard case .icon(let icon) = choice, case .emoji(let emoji) = GoalIcon(icon) else { return }
		recentEmoji = Array(([emoji] + recentEmoji.filter { $0 != emoji }).prefix(Self.recentLimit))
		defaults.set(recentEmoji, forKey: Self.recentEmojiKey)
	}

	/// Reads a file and shrinks it off the main actor. Nothing is kept until Save.
	public func takeImage(at file: URL) async {
		await takeImage { try IdentityImage.png(fileAt: file) }
	}

	public func takeImage(_ data: Data) async {
		await takeImage { try IdentityImage.png(from: data) }
	}

	private func takeImage(_ read: @escaping @Sendable () throws -> Data) async {
		tab = .image
		let this = UUID()
		reading = this
		let result = await Task.detached(priority: .userInitiated) { Result(catching: read) }.value
		guard reading == this else { return }
		reading = nil
		switch result {
		case .success(let png): choose(.image(png))
		case .failure(let error): problem = IconWords.problem(error)
		}
	}
}

public enum IconWords {
	static func problem(_ error: any Error) -> String {
		switch error as? IdentityImage.Failure {
		case .fileTooLarge: "That file is over 20 MB. Choose a smaller one."
		case .dimensionsTooLarge: "That image is over 20,000 pixels on a side or 64 million pixels in all. Choose a smaller one."
		case .cannotShrink: "We couldn't shrink that image enough to use it. Choose a smaller one."
		default: "That file isn't an image we can read."
		}
	}

	public static func title(_ name: String) -> String { "Icon for \(name)" }
	public static let titleWithoutName = "Icon"
	public static let useLetter = "Use First Letter"
	public static let search = "Search symbols"
	public static func noMatch(_ query: String) -> String { "No symbol matches \u{201C}\(query)\u{201D}." }
	public static let recent = "Recently used"
	public static let dropHere = "Drop an image here, or paste one"
	public static let chooseImage = "Choose Image\u{2026}"
	public static let change = "Change Icon\u{2026}"
	public static let changeSpoken = "Change icon"

	public static func tab(_ tab: IconPickerModel.Tab) -> String {
		switch tab {
		case .symbol: "Symbol"
		case .emoji: "Emoji"
		case .image: "Image"
		}
	}
}
