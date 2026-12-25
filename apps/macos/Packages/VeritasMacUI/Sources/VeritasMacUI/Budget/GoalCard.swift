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

/// A goal's progress ring. When the person's own edit reaches the goal, a
/// bright point runs the last stretch, the ring swells once, one ripple leaves
/// it and the check draws itself (`GoalClosingRun`, design/motion.md, CEL-3).
/// Any other change into reached, and every change under Reduce Motion, closes
/// it plainly with the check already drawn.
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
	@Environment(\.effectStarted) private var effectStarted
	@Environment(\.colorScheme) private var colorScheme
	@State private var run: (start: Date, from: Double)?

	/// The ring the closing run was designed on; smaller rings scale it down.
	static let designSize: CGFloat = 88
	static let rippleReach: CGFloat = 16
	static let swellWidth: CGFloat = 2

	private struct Progress: Equatable {
		let state: GoalState
		let fraction: Double
	}

	private var fraction: Double {
		Double(goal.progressPercent) / 100
	}

	private var isReached: Bool { goal.state == .reached }

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	private var scale: CGFloat { size / Self.designSize }

	private var ringColor: Color { Color(tone == .neutral ? ColorToken.moneyNeutral : tone.fill) }

	var body: some View {
		ZStack {
			Circle().stroke(Color.track, lineWidth: lineWidth)
			Group {
				Circle()
					.trim(from: 0, to: fraction)
					.stroke(ringColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
					.rotationEffect(.degrees(-90))
					.motion(.fast, value: fraction)
				if isReached {
					GoalCheck()
						.stroke(Color(tone.text), style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round, lineJoin: .round))
						.frame(width: 24 * scale, height: 17 * scale)
						.offset(y: -0.5 * scale)
						.motionTransition(.fade)
				} else if showsPercent {
					Text("\(goal.progressPercent)%")
						.font(.figures(.title, weight: .bold))
				}
			}
			.opacity(run == nil ? 1 : 0)
		}
		.frame(width: size, height: size)
		.padding(lineWidth / 2)
		.overlay {
			if let run {
				TimelineView(.animation) { timeline in
					let elapsed = timeline.date.timeIntervalSince(run.start) / Motion.timeScale
					let frame = GoalClosingRun.frame(at: elapsed, from: run.from)
					Canvas { context, canvas in
						let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
						draw(frame, in: context, center: center)
						if showsPercent, elapsed < Motion.Duration.fast {
							var fading = context
							fading.opacity = 1 - elapsed / Motion.Duration.fast
							fading.draw(Text("\(Int((run.from * 100).rounded()))%").font(.figures(.title, weight: .bold)), at: center)
						}
					}
				}
				.frame(width: size * 2, height: size * 2)
			}
		}
		.motion(.fast, value: isReached)
		.onChange(of: Progress(state: goal.state, fraction: fraction)) { old, new in
			guard Celebrations.goalReachedPlays(from: old.state, to: new.state, isOn: celebrates, reduceMotion: reduceMotion, isOwnEdit: isOwnEdit()) else { return }
			run = (.now, old.fraction)
			effectStarted?(.goalReached)
		}
		.task(id: run?.start) {
			guard run != nil else { return }
			try? await Task.sleep(for: .seconds(GoalClosingRun.duration * Motion.timeScale))
			guard !Task.isCancelled else { return }
			run = nil
		}
		.accessibilityHidden(true)
	}

	private func draw(_ frame: GoalClosingRun.Frame, in context: GraphicsContext, center: CGPoint) {
		let radius = size / 2
		let top = Angle.degrees(-90)
		let end = Angle.radians(top.radians + 2 * .pi * frame.fraction)
		func arc(from start: Angle, to finish: Angle) -> Path {
			Path { $0.addArc(center: center, radius: radius, startAngle: start, endAngle: finish, clockwise: false) }
		}
		let width = lineWidth + Self.swellWidth * scale * frame.swell
		context.stroke(arc(from: top, to: end), with: .color(ringColor), style: StrokeStyle(lineWidth: width, lineCap: .round))
		if frame.head > 0 {
			let isLight = colorScheme == .light
			var lit = context
			if !isLight { lit.addFilter(.shadow(color: Color(tone.text).opacity(0.45), radius: 1.5 * scale)) }
			let step = 0.045
			for segment in 0..<10 {
				var tail = lit
				tail.opacity = frame.head * 0.9 * (1 - Double(segment) / 10)
				let from = Angle.radians(end.radians - Double(segment + 1) * step), to = Angle.radians(end.radians - Double(segment) * step)
				tail.stroke(arc(from: from, to: to), with: .color(.textOnAccent), style: StrokeStyle(lineWidth: max(lineWidth - 3 * scale, 1)))
			}
			let point = CGPoint(x: center.x + cos(end.radians) * radius, y: center.y + sin(end.radians) * radius)
			let glow = (isLight ? 8 : 12) * scale
			var light = lit
			light.opacity = frame.head
			light.fill(
				Path(ellipseIn: CGRect(x: point.x - glow, y: point.y - glow, width: 2 * glow, height: 2 * glow)),
				with: .radialGradient(Gradient(colors: [Color.textOnAccent.opacity(0.95), Color.textOnAccent.opacity(0)]), center: point, startRadius: 0, endRadius: glow)
			)
			if isLight {
				let core = 0.45 * lineWidth
				light.fill(Path(ellipseIn: CGRect(x: point.x - core, y: point.y - core, width: 2 * core, height: 2 * core)), with: .color(.textOnAccent))
			}
		}
		if let ripple = frame.ripple {
			var ring = context
			ring.opacity = ripple.opacity
			let reach = radius + lineWidth / 2 + Self.rippleReach * scale * ripple.spread
			ring.stroke(Path(ellipseIn: CGRect(x: center.x - reach, y: center.y - reach, width: 2 * reach, height: 2 * reach)), with: .color(Color(tone.text)), lineWidth: 2 * ripple.weight + 0.5)
		}
		if frame.check > 0 {
			let box = CGRect(x: center.x - 12 * scale, y: center.y - 9 * scale, width: 24 * scale, height: 17 * scale)
			context.stroke(GoalCheck().path(in: box).trimmedPath(from: 0, to: frame.check), with: .color(Color(tone.text)), style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round, lineJoin: .round))
		}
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
