import SwiftUI
import VeritasDesign
import VeritasKit

/// The six ways a budget can start, two by three.
struct SourceTiles: View {
	let sources: [OnboardingFlow.Source]
	let chosen: OnboardingFlow.Source?
	let identifier: (OnboardingFlow.Source) -> String
	let choose: (OnboardingFlow.Source) -> Void
	/// A double-click chooses and continues.
	let open: (OnboardingFlow.Source) -> Void

	var body: some View {
		AnswerGroup(OnboardingWords.Source.title, answers: sources, chosen: chosen, columns: 2, choose: choose) { source, pick in
			AnswerTile(
				OnboardingWords.Source.title(source), line: OnboardingWords.Source.line(source), symbol: source.symbol,
				isSelected: chosen == source, identifier: identifier(source), action: pick
			)
			.simultaneousGesture(TapGesture(count: 2).onEnded { open(source) })
		}
	}
}

/// Answer tiles as one radio group: arrows move the choice, and VoiceOver
/// reads the question as the group's name. When a choice does something at
/// once, as in the lesson, arrows only point at a tile, and Space or Return
/// chooses it.
struct AnswerGroup<Answer: Hashable, Tile: View>: View {
	let question: String
	let answers: [Answer]
	let chosen: Answer?
	let columns: Int
	let asksToConfirm: Bool
	/// An arrow has moved off the choice, so Return means this tile and not the step's button.
	let isPointing: Binding<Bool>
	let choose: (Answer) -> Void
	/// The tile's action is the second argument, so a click, a key and VoiceOver all choose the same way.
	@ViewBuilder let tile: (Answer, @escaping () -> Void) -> Tile
	@Environment(\.stepReveal) private var reveal
	@FocusState private var isFocused: Bool
	@State private var pointedAt: Answer?

	init(_ question: String, answers: [Answer], chosen: Answer?, columns: Int, asksToConfirm: Bool = false, isPointing: Binding<Bool> = .constant(false), choose: @escaping (Answer) -> Void, @ViewBuilder tile: @escaping (Answer, @escaping () -> Void) -> Tile) {
		self.question = question
		self.answers = answers
		self.chosen = chosen
		self.columns = columns
		self.asksToConfirm = asksToConfirm
		self.isPointing = isPointing
		self.choose = choose
		self.tile = tile
	}

	private var focused: Answer? { isFocused ? pointedAt ?? chosen ?? answers.first : nil }

	var body: some View {
		LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s3), count: columns), alignment: .leading, spacing: Spacing.s3) {
			ForEach(answers, id: \.self) { answer in
				tile(answer) { pick(answer) }
					.overlay {
						RoundedRectangle(cornerRadius: Radius.section + 2 * Spacing.s0)
							.strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: Spacing.s0)
							.padding(-2 * Spacing.s0)
							.opacity(focused == answer ? 1 : 0)
							.allowsHitTesting(false)
					}
					.id(answer)
			}
		}
		.focusable(interactions: .edit)
		.focused($isFocused)
		.focusEffectDisabled()
		.focusOnAppear($isFocused, when: chosen != nil || asksToConfirm)
		.onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
			let from = asksToConfirm ? focused : chosen
			guard let next = Self.neighbor(of: from, toward: press.key, in: answers, columns: columns) else { return .ignored }
			if asksToConfirm { pointedAt = next } else { choose(next) }
			reveal(next)
			return .handled
		}
		.onKeyPress(keys: [.space, .return]) { press in
			guard asksToConfirm || press.key == .space, let focused, focused != chosen else { return .ignored }
			choose(focused)
			return .handled
		}
		.onChange(of: chosen) { if pointedAt == chosen { pointedAt = nil } }
		.onChange(of: answers) { pointedAt = nil }
		.onChange(of: isFocused) { pointedAt = nil }
		.onChange(of: pointedAt != nil && pointedAt != chosen) { _, isOff in isPointing.wrappedValue = isOff }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(question)
	}

	/// The arrow's tile is forgotten, even when this one was chosen already.
	private func pick(_ answer: Answer) {
		pointedAt = nil
		choose(answer)
	}

	/// The answer an arrow key reaches. Nothing chosen starts at the first.
	static func neighbor(of chosen: Answer?, toward key: KeyEquivalent, in answers: [Answer], columns: Int) -> Answer? {
		guard let chosen, let index = answers.firstIndex(of: chosen) else { return answers.first }
		let step = switch key {
		case .upArrow: -columns
		case .downArrow: columns
		case .leftArrow: columns > 1 ? -1 : 0
		case .rightArrow: columns > 1 ? 1 : 0
		default: 0
		}
		return answers.indices.contains(index + step) ? answers[index + step] : chosen
	}
}
