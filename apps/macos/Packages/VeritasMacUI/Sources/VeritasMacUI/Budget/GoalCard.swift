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

/// A goal's progress ring. When the person's own edit reaches the target it closes and turns over
/// to the goal's medal, which is what a reached goal shows from then on.
struct GoalRing: View {
	let goal: GoalSummary
	let tone: VeritasDesign.MoneyTone
	let size: CGFloat
	let lineWidth: CGFloat
	var showsPercent = false
	/// Whether the change that just arrived was the person's own edit (CEL-3).
	var isOwnEdit: () -> Bool = { false }
	@AppStorage(Celebrations.goalReachedKey, store: AppPreferences.store) private var celebrates = true
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.holdsStill) private var holdsStill
	@Environment(\.effectStarted) private var effectStarted
	@State private var strike: (start: Date, from: Double)?

	private struct Progress: Equatable {
		let state: GoalState
		let fraction: Double
	}

	private var fraction: Double {
		Double(goal.progressPercent) / 100
	}

	private var isReached: Bool { goal.state == .reached }

	private var ringColor: Color { Color(tone == .neutral ? ColorToken.moneyNeutral : tone.fill) }

	var body: some View {
		PlayedOnce(from: strike?.start, length: GoalStrike.length) { time in
			face(time.map { GoalStrike.frame(at: $0, from: strike?.from ?? 0) })
		}
		.frame(width: size + lineWidth, height: size + lineWidth)
		.motion(.fast, value: isReached)
		.onChange(of: Progress(state: goal.state, fraction: fraction)) { old, new in
			guard Celebrations.goalReachedPlays(from: old.state, to: new.state, isOn: celebrates, reduceMotion: holdsStill ?? systemReduceMotion, isOwnEdit: isOwnEdit()) else { return strike = nil }
			strike = (.now, old.fraction)
			effectStarted?(.goalReached)
		}
		.accessibilityHidden(true)
	}

	private func face(_ frame: GoalStrike.Frame?) -> some View {
		ZStack {
			if frame?.showsMedal ?? (isReached && celebrates) {
				GoalMedal(size: size + lineWidth, ink: Color(tone.text), metal: .tone(.success, .wash)) { device($0) }
					.transition(.identity)
			} else {
				ring(frame?.fraction ?? fraction, isPlaying: frame != nil)
					.transition(.identity)
			}
		}
		.scaleEffect(x: max(frame?.width ?? 1, 0.02))
	}

	private func ring(_ fraction: Double, isPlaying: Bool) -> some View {
		ZStack {
			Circle().stroke(Color.track, lineWidth: lineWidth)
			Circle()
				.trim(from: 0, to: fraction)
				.stroke(ringColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.motion(.fast, value: isPlaying ? 0 : fraction)
			if isReached, !isPlaying {
				check(width: size * 0.27)
			} else if showsPercent, !isPlaying {
				Text("\(goal.progressPercent)%")
					.font(.figures(.title, weight: .bold))
			}
		}
		.padding(lineWidth / 2)
	}

	@ViewBuilder private func device(_ size: CGFloat) -> some View {
		if let icon = GoalIcon(goal.icon), icon.isDrawable {
			GoalIconView(icon: icon, size: size, ink: Color(tone.text))
		} else {
			check(width: size)
		}
	}

	private func check(width: CGFloat) -> some View {
		GoalCheck()
			.stroke(Color(tone.text), style: StrokeStyle(lineWidth: width / 6, lineCap: .round, lineJoin: .round))
			.frame(width: width, height: width * 17 / 24)
	}
}

/// The check a reached goal shows, drawn as one stroke so it can draw itself.
struct GoalCheck: Shape {
	func path(in rect: CGRect) -> Path {
		Path { path in
			path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 9 / 17))
			path.addLine(to: CGPoint(x: rect.minX + rect.width / 3, y: rect.maxY))
			path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
		}
	}
}
