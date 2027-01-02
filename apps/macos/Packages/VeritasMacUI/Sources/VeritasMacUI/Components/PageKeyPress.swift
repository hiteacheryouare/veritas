import SwiftUI

private struct PageKeyPress: ViewModifier {
	enum Match {
		case keys(Set<KeyEquivalent>)
		case characters(CharacterSet)
	}

	let match: Match
	let phases: KeyPress.Phases
	let action: (KeyPress) -> KeyPress.Result
	@Environment(\.isEnabled) private var isEnabled

	func body(content: Content) -> some View {
		switch match {
		case .keys(let keys): content.onKeyPress(keys: keys, phases: phases, action: guarded)
		case .characters(let characters): content.onKeyPress(characters: characters, phases: phases, action: guarded)
		}
	}

	private func guarded(_ press: KeyPress) -> KeyPress.Result {
		isEnabled ? action(press) : .ignored
	}
}

extension View {
	func pageSwallowsArrows() -> some View {
		pageKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
			press.modifiers.isDisjoint(with: BudgetKeys.chordKeys) ? .handled : .ignored
		}
	}

	/// A page's own key handler. A dialog over the page disables it, and then the handler lets every key
	/// pass, so the dialog gets Return while the page keeps its focus and its place.
	func pageKeyPress(keys: Set<KeyEquivalent>, phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View {
		modifier(PageKeyPress(match: .keys(keys), phases: phases, action: action))
	}

	func pageKeyPress(_ key: KeyEquivalent, action: @escaping () -> KeyPress.Result) -> some View {
		modifier(PageKeyPress(match: .keys([key]), phases: [.down, .repeat]) { _ in action() })
	}

	func pageKeyPress(characters: CharacterSet, phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View {
		modifier(PageKeyPress(match: .characters(characters), phases: phases, action: action))
	}
}
