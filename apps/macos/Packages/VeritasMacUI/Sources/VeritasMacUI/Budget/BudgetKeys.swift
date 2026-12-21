import SwiftUI

/// What an arrow key does on the Budget screen. AppKit marks every arrow key
/// with the numeric-pad and function flags, so only the chord keys decide.
enum BudgetKeys {
	enum Action: Equatable {
		case moveSelection(Int)
		case moveToGroup(Int)
		/// ← and →: the neighbouring month, with several months on screen.
		case moveMonth(Int)
	}

	static let chordKeys: EventModifiers = [.command, .option, .shift, .control]

	static func action(for key: KeyEquivalent, modifiers: EventModifiers) -> Action? {
		let chord = modifiers.intersection(chordKeys)
		switch (key, chord) {
		case (.leftArrow, []): return .moveMonth(-1)
		case (.rightArrow, []): return .moveMonth(1)
		case (.upArrow, []): return .moveSelection(-1)
		case (.downArrow, []): return .moveSelection(1)
		case (.upArrow, .option): return .moveToGroup(-1)
		case (.downArrow, .option): return .moveToGroup(1)
		default: return nil
		}
	}
}

/// A screen's month stepping, published for its window, so Go › Previous
/// Month and Next Month (⌘← ⌘→) work wherever focus is. In a text field
/// those keys still move the caret (VeritasCommands).
struct BudgetMonthActions {
	let canGoBack: Bool
	let canGoForward: Bool
	let previous: () -> Void
	let next: () -> Void
}

extension FocusedValues {
	@Entry var budgetMonths: BudgetMonthActions?
}
