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
		AnswerGroup(OnboardingWords.Source.title, answers: sources, chosen: chosen, columns: 2, choose: choose) { source in
			AnswerTile(
				OnboardingWords.Source.title(source), line: OnboardingWords.Source.line(source), symbol: source.symbol,
				isSelected: chosen == source, identifier: identifier(source)
			) {
				choose(source)
			}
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
	let choose: (Answer) -> Void
	@ViewBuilder let tile: (Answer) -> Tile
	@FocusState private var isFocused: Bool
	@State private var pointedAt: Answer?

	init(_ question: String, answers: [Answer], chosen: Answer?, columns: Int, asksToConfirm: Bool = false, choose: @escaping (Answer) -> Void, @ViewBuilder tile: @escaping (Answer) -> Tile) {
		self.question = question
		self.answers = answers
		self.chosen = chosen
		self.columns = columns
		self.asksToConfirm = asksToConfirm
		self.choose = choose
		self.tile = tile
	}

	var body: some View {
		LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s3), count: columns), alignment: .leading, spacing: Spacing.s3) {
			ForEach(answers, id: \.self) { answer in
				tile(answer)
					.overlay {
						RoundedRectangle(cornerRadius: Radius.section)
							.strokeBorder(Color.focusRing, lineWidth: 2)
							.opacity(isFocused && pointedAt == answer && chosen != answer ? 1 : 0)
							.allowsHitTesting(false)
					}
			}
		}
		.focusable(interactions: .edit)
		.focused($isFocused)
		.focusEffectDisabled()
		.focusOnAppear($isFocused, when: chosen != nil || asksToConfirm)
		.onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
			guard let next = Self.neighbor(of: pointedAt ?? chosen, toward: press.key, in: answers, columns: columns) else { return .ignored }
			if asksToConfirm { pointedAt = next } else { choose(next) }
			return .handled
		}
		.onKeyPress(keys: [.space, .return]) { _ in
			guard asksToConfirm, let pointedAt, pointedAt != chosen else { return .ignored }
			choose(pointedAt)
			return .handled
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel(question)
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
