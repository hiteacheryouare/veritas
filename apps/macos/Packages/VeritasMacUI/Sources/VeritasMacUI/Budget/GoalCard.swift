import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Up to two goals under the To Budget card, sharing its width and edges.
/// One goal takes the left half, so its edge still lines up with the card's.
struct GoalCardRow: View {
	let goals: [GoalSummary]
	let format: MoneyFormat
	var isOwnEdit: () -> Bool = { false }

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.s4) {
			ForEach(goals) { goal in
				GoalCard(goal: goal, format: format, isOwnEdit: isOwnEdit)
					.reportsFrame("budget.goal.\(goal.id)")
			}
			if goals.count == 1 {
				Color.clear.frame(minWidth: 0, maxWidth: .infinity, maxHeight: 0)
			}
		}
		.frame(maxWidth: ToBudgetCard.maxWidth)
	}
}

/// A goal on the Budget overview: a ring, the progress and where it stands.
struct GoalCard: View {
	let goal: GoalSummary
	let format: MoneyFormat
	var isOwnEdit: () -> Bool = { false }

	private var words: GoalWords { GoalWords(goal, format: format) }

	var body: some View {
		HStack(spacing: Spacing.s3) {
			GoalRing(goal: goal, tone: words.tone, size: Size.ring, lineWidth: 5, isOwnEdit: isOwnEdit)
			VStack(alignment: .leading, spacing: Spacing.s0) {
				HStack(spacing: Spacing.s1) {
					if let icon = GoalIcon(goal.icon) {
						GoalIconView(icon: icon, size: 13)
					}
					Text(goal.name)
						.font(.text(.body, weight: .semibold))
				}
				GoalProgress(goal: goal, format: format)
				Label {
					Moment(words.note, emoji: words.flourish)
				} icon: {
					Image(systemName: words.tone.symbol ?? "checkmark.circle").imageScale(.small)
				}
				.font(.text(.caption))
				.foregroundStyle(Color(words.tone.text))
				.lineLimit(1)
				.fixedSize()
				.padding(.top, 1)
			}
			Spacer(minLength: 0)
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s3)
		.frame(minWidth: 280, maxWidth: .infinity, alignment: .leading)
		.fixedSize(horizontal: false, vertical: true)
		.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
		.overlay(RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped))
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("\(goal.name), \(format.wholeCurrency(goal.progressAmount)) of \(format.wholeCurrency(goal.target)), \(words.note)")
		.accessibilityIdentifier("goal.\(goal.id)")
	}
}

struct GoalProgress: View {
	let goal: GoalSummary
	let format: MoneyFormat

	var body: some View {
		HStack(spacing: Spacing.s1) {
			Text(format.wholeCurrency(goal.progressAmount)).font(.figures(.body, weight: .semibold))
			Text("of")
			Text(format.wholeCurrency(goal.target)).font(.figures(.body, weight: .semibold))
		}
		.font(.text(.body))
	}
}

/// A goal's progress ring. When the person's own edit reaches the goal it
/// closes with `settle`, the check grows in and one small burst rises from it
/// (design/motion.md, CEL-3). Any other change into reached, and every change
/// under Reduce Motion, closes it plainly.
struct GoalRing: View {
	let goal: GoalSummary
	let tone: VeritasDesign.MoneyTone
	let size: CGFloat
	let lineWidth: CGFloat
	var showsPercent = false
	/// Whether the change that just arrived was the person's own edit (CEL-3).
	var isOwnEdit: () -> Bool = { false }
	/// Tests set this to pin Reduce Motion on or off.
	var isStill: Bool?
	@AppStorage(Celebrations.goalReachedKey, store: AppPreferences.store) private var celebrates = true
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@State private var bursts = 0
	@State private var shownState: GoalState?

	private var fraction: Double {
		Double(goal.progressPercent) / 100
	}

	private var isReached: Bool { goal.state == .reached }

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	private func plays(from old: GoalState, to new: GoalState) -> Bool {
		Celebrations.goalReachedPlays(from: old, to: new, isOn: celebrates, reduceMotion: reduceMotion, isOwnEdit: isOwnEdit())
	}

	var body: some View {
		let celebrating = plays(from: shownState ?? goal.state, to: goal.state)
		ZStack {
			Circle().stroke(Color.track, lineWidth: lineWidth)
			Circle()
				.trim(from: 0, to: fraction)
				.stroke(Color(tone == .neutral ? ColorToken.moneyNeutral : tone.fill), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.motion(celebrating ? .settle : .fast, value: fraction)
			if isReached {
				Image(systemName: "checkmark")
					.font(.text(showsPercent ? .title : .body, weight: .bold))
					.foregroundStyle(Color(tone.text))
					.motionTransition(celebrating ? .grow : .fade)
			} else if showsPercent {
				Text("\(goal.progressPercent)%")
					.font(.figures(.title, weight: .bold))
			}
		}
		.frame(width: size, height: size)
		.padding(lineWidth / 2)
		.overlay {
			ConfettiBurstView(trigger: bursts, originY: size * 2, count: Celebrations.goalReachedPieces, isStill: isStill)
				.frame(width: size * 4, height: size * 4)
		}
		.motion(celebrating ? .sheet : .fast, value: isReached)
		.onAppear { shownState = goal.state }
		.onChange(of: goal.state) { old, new in
			if plays(from: old, to: new) { bursts += 1 }
			shownState = new
		}
		.accessibilityHidden(true)
	}
}
