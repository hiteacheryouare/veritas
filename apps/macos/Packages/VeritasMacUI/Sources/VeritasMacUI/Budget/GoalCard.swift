import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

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
		.frame(minWidth: 280)
		.fixedSize()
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

/// A goal's progress ring. On the change into reached it closes with `settle`,
/// the check grows in and one small burst rises from it (design/motion.md),
/// once, and never under Reduce Motion, where the check simply appears.
struct GoalRing: View {
	let goal: GoalSummary
	let tone: VeritasDesign.MoneyTone
	let size: CGFloat
	let lineWidth: CGFloat
	var showsPercent = false
	/// Whether the change that just arrived was the person's own edit (CEL-3).
	var isOwnEdit: () -> Bool = { false }
	@AppStorage(Celebrations.goalReachedKey, store: AppPreferences.store) private var celebrates = true
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var bursts = 0

	private var fraction: Double {
		Double(goal.progressPercent) / 100
	}

	private var isReached: Bool { goal.state == .reached }

	var body: some View {
		ZStack {
			Circle().stroke(Color.track, lineWidth: lineWidth)
			Circle()
				.trim(from: 0, to: fraction)
				.stroke(Color(tone == .neutral ? ColorToken.moneyNeutral : tone.fill), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.motion(isReached && celebrates ? .settle : .fast, value: fraction)
			if isReached {
				Image(systemName: "checkmark")
					.font(.text(showsPercent ? .title : .body, weight: .bold))
					.foregroundStyle(Color(tone.text))
					.motionTransition(celebrates ? .grow : .fade)
			} else if showsPercent {
				Text("\(goal.progressPercent)%")
					.font(.figures(.title, weight: .bold))
			}
		}
		.frame(width: size, height: size)
		.padding(lineWidth / 2)
		.overlay {
			ConfettiBurstView(trigger: bursts, originY: size * 2, count: Celebrations.goalReachedPieces)
				.frame(width: size * 4, height: size * 4)
		}
		.motion(.sheet, value: isReached)
		.onChange(of: goal.state) { old, new in
			guard celebrates, !reduceMotion, isOwnEdit(), Celebrations.goalReached(from: old, to: new) else { return }
			bursts += 1
		}
		.accessibilityHidden(true)
	}
}
