import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// When a seasonal layer may move (design/motion.md, Loops): never under
/// Reduce Motion, and not while its window is inactive or after a minute
/// without input.
enum SeasonalMotion {
	static func isRunning(reduceMotion: Bool, isWindowActive: Bool, isIdle: Bool) -> Bool {
		!reduceMotion && isWindowActive && !isIdle
	}

	/// A repeatable spread of numbers in 0..<1, so every launch draws the same sky.
	static func scatter(_ index: Int, _ salt: Int) -> Double {
		var value = UInt64(truncatingIfNeeded: index &* 2_654_435_761 &+ salt &* 40_503 &+ 1)
		value ^= value >> 13
		value = value &* 0x5bd1_e995
		value ^= value >> 15
		return Double(value % 10_000) / 10_000
	}
}

/// Leaves: six drift down once and rest on the header's bottom edge for the day.
enum Leaves {
	struct Leaf {
		let point: CGPoint
		let angle: Angle
		let color: ColorToken
	}

	static let count = 6
	static let size: CGFloat = 9

	static func leaves(at time: TimeInterval, in area: CGSize, reduceMotion: Bool, hasFallen: Bool) -> [Leaf] {
		(0..<count).map { index in
			let delay = SeasonalMotion.scatter(index, 5) * 2
			let progress = reduceMotion || hasFallen ? 1 : min(max((time - delay) / Motion.Duration.leaves, 0), 1)
			let restX = (Double(index) + 0.3 + 0.4 * SeasonalMotion.scatter(index, 6)) / Double(count) * area.width
			let sway = sin(progress * 3 * .pi) * 10 * (1 - progress)
			let y = -size + progress * (area.height - size / 2)
			let angle = Angle(degrees: 360 * (1 - progress) * SeasonalMotion.scatter(index, 7) + 30 * SeasonalMotion.scatter(index, 8) - 15)
			return Leaf(point: CGPoint(x: restX + sway, y: y), angle: angle, color: ColorToken.seasonalLeaves[index % ColorToken.seasonalLeaves.count])
		}
	}

	/// When the last leaf has landed, from the moment the first one lets go.
	static let landing = 2 + Motion.Duration.leaves

	static func hasLanded(at time: TimeInterval) -> Bool {
		time >= landing
	}
}

/// Fireworks: shells of sparks that burst behind the lockup, each spark with
/// a short trail, a little gravity and a twinkle as it fades. The New Year gets
/// three shells; the budget's birthday gets one.
enum Fireworks {
	struct Shell {
		let offset: CGPoint
		let delay: Double
		let sparks: Int
		/// The shell's one color by index, or `nil` to cycle the colors spark by spark.
		let color: Int?
	}

	struct Spark: Equatable {
		let head: CGPoint
		let tail: CGPoint
		let opacity: Double
		let color: Int
	}

	/// The bright point where a shell bursts, gone within a tenth of its life.
	struct Flash: Equatable {
		let center: CGPoint
		let radius: CGFloat
		let opacity: Double
		let color: Int
	}

	static let newYear = [
		Shell(offset: CGPoint(x: -20, y: 4), delay: 0, sparks: 22, color: 0),
		Shell(offset: CGPoint(x: 20, y: 0), delay: 0.32, sparks: 26, color: 1),
		Shell(offset: CGPoint(x: 2, y: 10), delay: 0.64, sparks: 18, color: 2)
	]
	static let birthday = [Shell(offset: .zero, delay: 0, sparks: 28, color: nil)]
	static let colorCount = 3
	/// One shell's life, from burst to its last spark.
	static let life = 1.6
	static let reach: CGFloat = 20
	static let fall: CGFloat = 14
	/// How much of a shell's life each trail spans.
	static let trail = 0.13

	/// Where the shells burst: the empty right part of the header, level with
	/// the lockup, so no spark crosses the wordmark or the budget's name.
	static func center(in size: CGSize, lockupY: CGFloat) -> CGPoint {
		CGPoint(x: size.width * 0.73, y: lockupY)
	}

	static func duration(of shells: [Shell]) -> Double {
		(shells.map(\.delay).max() ?? 0) + life
	}

	static func sparks(at time: TimeInterval, around center: CGPoint, shells: [Shell] = newYear, reduceMotion: Bool) -> (sparks: [Spark], flashes: [Flash]) {
		guard !reduceMotion else { return ([], []) }
		var sparks: [Spark] = []
		var flashes: [Flash] = []
		for (index, shell) in shells.enumerated() {
			let progress = (time - shell.delay) / life
			guard progress > 0, progress < 1 else { continue }
			let origin = CGPoint(x: center.x + shell.offset.x, y: center.y + shell.offset.y)
			if progress < 0.1 {
				let left = 1 - progress / 0.1
				flashes.append(Flash(center: origin, radius: 3.5 * left + 1, opacity: 0.8 * left, color: shell.color ?? 0))
			}
			for spark in 0..<shell.sparks {
				let seed = index * 50 + spark
				let angle = Double(spark) / Double(shell.sparks) * 2 * .pi + (SeasonalMotion.scatter(seed, 21) - 0.5) * 0.6
				let strength = 0.4 + 0.6 * SeasonalMotion.scatter(seed, 22)
				func point(_ share: Double) -> CGPoint {
					let distance = reach * strength * (1 - pow(1 - share, 2.4))
					return CGPoint(x: origin.x + cos(angle) * distance, y: origin.y + sin(angle) * distance + fall * share * share)
				}
				let twinkle = progress > 0.55 ? 0.5 + 0.5 * sin(time * 38 + Double(seed) * 1.7) : 1
				sparks.append(Spark(
					head: point(progress), tail: point(max(0, progress - trail)),
					opacity: pow(1 - progress, 1.2) * twinkle,
					color: shell.color ?? spark % colorCount
				))
			}
		}
		return (sparks, flashes)
	}
}

/// Draws `Fireworks` from `start`, in the accent, the brand secondary and spark
/// gold. A spark over text, such as a long budget name, dims as snow does.
struct FireworksView: View {
	let start: Date
	let lockupY: CGFloat
	let shells: [Fireworks.Shell]
	let running: Bool
	let reduceMotion: Bool
	var clearOf: [CGRect] = []

	var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { timeline in
			let time = timeline.date.timeIntervalSince(start) / Motion.timeScale
			Canvas { context, size in
				let colors: [Color] = [.accent, .brandSecondary, .seasonalSpark]
				let frame = Fireworks.sparks(at: time, around: Fireworks.center(in: size, lockupY: lockupY), shells: shells, reduceMotion: reduceMotion)
				for flash in frame.flashes {
					var piece = context
					piece.opacity = flash.opacity
					piece.fill(Path(ellipseIn: CGRect(x: flash.center.x - flash.radius, y: flash.center.y - flash.radius, width: 2 * flash.radius, height: 2 * flash.radius)), with: .color(colors[flash.color]))
				}
				for spark in frame.sparks {
					var piece = context
					let isOverText = clearOf.contains { $0.insetBy(dx: -2, dy: -2).contains(spark.head) }
					piece.opacity = spark.opacity * (isOverText ? Snow.behindText : 1)
					var path = Path()
					path.move(to: spark.tail)
					path.addLine(to: spark.head)
					piece.stroke(path, with: .color(colors[spark.color]), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
				}
			}
		}
	}
}

/// The New Year's one-time sparkle on January's title: a few drawn sparks
/// that grow and fade in turn, placed by fractions of the title's frame.
enum Sparkle {
	struct Mark {
		let point: CGPoint
		let size: CGFloat
		let opacity: Double
	}

	static let spots: [(x: Double, y: Double, delay: Double)] = [(0.08, 0.2, 0), (0.92, 0.25, 0.15), (0.3, 0.85, 0.3), (0.72, 0.8, 0.45), (0.5, 0.1, 0.6)]
	static let twinkle = 0.8
	static let size: CGFloat = 9
	static var duration: Double { (spots.map(\.delay).max() ?? 0) + twinkle }

	static func marks(at time: TimeInterval, in frame: CGSize, reduceMotion: Bool) -> [Mark] {
		guard !reduceMotion, time >= 0, time < duration else { return [] }
		return spots.compactMap { spot in
			let progress = (time - spot.delay) / twinkle
			guard progress > 0, progress < 1 else { return nil }
			let swell = sin(progress * .pi)
			return Mark(point: CGPoint(x: frame.width * spot.x, y: frame.height * spot.y), size: size * swell, opacity: swell)
		}
	}
}

/// Pauses the seasonal loops after a minute with no input, and wakes them on the next.
@MainActor @Observable
final class InputIdle {
	static let shared = InputIdle()

	private(set) var isIdle = false
	@ObservationIgnored var limit: Duration = .seconds(60)
	@ObservationIgnored private var monitor: Any?
	@ObservationIgnored private var countdown: Task<Void, Never>?

	func start() {
		guard monitor == nil else { return }
		monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { event in
			MainActor.assumeIsolated { InputIdle.shared.touch() }
			return event
		}
		touch()
	}

	func touch() {
		if isIdle { isIdle = false }
		countdown?.cancel()
		let limit = limit
		countdown = Task { [weak self] in
			try? await Task.sleep(for: limit)
			guard !Task.isCancelled else { return }
			self?.isIdle = true
		}
	}
}

/// The sidebar header's content with its seasonal layers behind it. Text marked
/// `keepsSnowClear` reports its frame here, so no flake falls across it.
struct SeasonalHeader<Content: View>: View {
	let state: SeasonalState
	var isStill: Bool?
	@ViewBuilder let content: Content
	@State private var textFrames: [String: CGRect] = [:]

	var body: some View {
		content
			.coordinateSpace(.named(SnowClearing.space))
			.environment(\.snowClearingMoved) { id, frame in
				if textFrames[id] != frame { textFrames[id] = frame }
			}
			.background {
				SeasonalHeaderLayer(state: state, lockupCenter: CGPoint(x: Spacing.s4 + VeritasLockup.width(capHeight: SidebarLockup.capHeight) / 2, y: Spacing.s2 + SidebarLockup.capHeight), isStill: isStill, textFrames: textFrames.keys.sorted().compactMap { textFrames[$0] })
			}
	}
}

/// Reports a view's frame in the seasonal header, for the snow to fall around.
struct SnowClearing: ViewModifier {
	static let space = "seasonalHeader"

	let id: String
	@Environment(\.snowClearingMoved) private var moved

	func body(content: Content) -> some View {
		content
			.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { moved?(id, $0) }
			.onDisappear { moved?(id, nil) }
	}
}

extension View {
	func keepsSnowClear(_ id: String) -> some View {
		modifier(SnowClearing(id: id))
	}
}

extension EnvironmentValues {
	@Entry var snowClearingMoved: ((String, CGRect?) -> Void)? = nil
}

/// The layers behind the sidebar header: snow and its drift, leaves, and the
/// New Year's and the birthday's fireworks. Nothing here takes clicks or sits over text. Each one-time
/// effect starts its clock when it can first play (its layer on, the window
/// active and clear of the launch logo, the person not idle), and records its event only once it has played.
struct SeasonalHeaderLayer: View {
	let state: SeasonalState
	/// Where the lockup draws inside the header; the fireworks burst level with it.
	let lockupCenter: CGPoint
	/// Screenshots set this to draw the Reduce Motion form.
	var isStill: Bool?
	/// Where the header's text draws, for the snow to keep clear of.
	var textFrames: [CGRect] = []
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.controlActiveState) private var activeState
	@Environment(\.launchCovers) private var isCovered
	@Environment(\.effectStarted) private var effectStarted
	@AppStorage("seasonal.leavesFell", store: AppPreferences.store) private var leavesFell = ""
	@AppStorage("seasonal.leavesPreviewed", store: AppPreferences.store) private var leavesPreviewed = ""
	@AppStorage("seasonal.fireworksShown", store: AppPreferences.store) private var fireworksShown = ""
	@AppStorage("seasonal.fireworksPreviewed", store: AppPreferences.store) private var fireworksPreviewed = ""
	@AppStorage("seasonal.birthdayShown", store: AppPreferences.store) private var birthdayShown = ""
	@AppStorage("seasonal.birthdayPreviewed", store: AppPreferences.store) private var birthdayPreviewed = ""
	@State private var leavesStart: Date?
	@State private var fireworksStart: Date?
	@State private var birthdayStart: Date?

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	private var running: Bool {
		SeasonalMotion.isRunning(reduceMotion: reduceMotion, isWindowActive: activeState != .inactive, isIdle: InputIdle.shared.isIdle)
	}

	/// A preview records in its own slot, so it never uses up the real event.
	private func isDue(_ layer: SeasonalLayer, in season: SeasonalState? = nil, shown: String, previewed: String) -> Bool {
		let state = season ?? state
		return state.marker(for: layer).map { $0 != (state.isPretend ? previewed : shown) } ?? false
	}

	private func due(_ layer: SeasonalLayer, shown: String, previewed: String) -> String? {
		guard running, !isCovered, isDue(layer, shown: shown, previewed: previewed) else { return nil }
		return state.marker(for: layer)
	}

	private var leavesDue: String? {
		leavesStart == nil ? due(.autumnLeaves, shown: leavesFell, previewed: leavesPreviewed) : nil
	}

	private var fireworksDue: String? {
		fireworksStart == nil ? due(.newYear, shown: fireworksShown, previewed: fireworksPreviewed) : nil
	}

	private var birthdayDue: String? {
		due(.budgetBirthday, shown: birthdayShown, previewed: birthdayPreviewed)
	}

	var body: some View {
		let running = running
		ZStack {
			FadingLayer(.snow, in: state, isStill: reduceMotion) { state in
				SnowField(isStill: isStill, clearOf: textFrames)
				SnowSettlingClock(marker: state.marker(for: .snow), isStill: isStill) { depth in
					SnowDriftView(depth: depth)
				}
			}
			FadingLayer(.autumnLeaves, in: state, isStill: reduceMotion) { state in
				let hasFallen = !isDue(.autumnLeaves, in: state, shown: leavesFell, previewed: leavesPreviewed)
				TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running || hasFallen || leavesStart == nil)) { timeline in
					let time = leavesStart.map { timeline.date.timeIntervalSince($0) / Motion.timeScale } ?? 0
					Canvas { context, size in
						for leaf in Leaves.leaves(at: time, in: size, reduceMotion: reduceMotion, hasFallen: hasFallen) {
							var piece = context
							piece.translateBy(x: leaf.point.x, y: leaf.point.y)
							piece.rotate(by: leaf.angle)
							piece.fill(LeafShape().path(in: CGRect(x: -Leaves.size / 2, y: -Leaves.size / 2, width: Leaves.size, height: Leaves.size)), with: .color(Color(leaf.color)))
						}
					}
				}
			}
			FadingLayer(.newYear, in: state, isStill: reduceMotion) { _ in
				if let fireworksStart {
					FireworksView(start: fireworksStart, lockupY: lockupCenter.y, shells: Fireworks.newYear, running: running, reduceMotion: reduceMotion, clearOf: textFrames)
				}
			}
			FadingLayer(.budgetBirthday, in: state, isStill: reduceMotion) { _ in
				if let birthdayStart {
					FireworksView(start: birthdayStart, lockupY: lockupCenter.y, shells: Fireworks.birthday, running: running, reduceMotion: reduceMotion, clearOf: textFrames)
				}
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.onAppear { InputIdle.shared.start() }
		.onChange(of: leavesDue, initial: true) { _, due in
			guard due != nil else { return }
			leavesStart = .now
			effectStarted?(.leaves)
		}
		.task(id: leavesStart) {
			guard leavesStart != nil, let marker = state.marker(for: .autumnLeaves) else { return }
			let isPreview = state.isPretend
			try? await Task.sleep(for: .seconds(Leaves.landing * Motion.timeScale))
			guard !Task.isCancelled else { return }
			if isPreview { leavesPreviewed = marker } else { leavesFell = marker }
			leavesStart = nil
		}
		.onChange(of: fireworksDue, initial: true) { _, due in
			guard due != nil else { return }
			fireworksStart = .now
			effectStarted?(.fireworks)
		}
		.task(id: fireworksStart) {
			guard fireworksStart != nil, let marker = state.marker(for: .newYear) else { return }
			let isPreview = state.isPretend
			try? await Task.sleep(for: .seconds(Motion.Duration.fireworks * Motion.timeScale))
			guard !Task.isCancelled else { return }
			if isPreview { fireworksPreviewed = marker } else { fireworksShown = marker }
			fireworksStart = nil
		}
		.onChange(of: birthdayDue, initial: true) { _, due in
			guard let due else { return }
			if state.isPretend { birthdayPreviewed = due } else { birthdayShown = due }
			birthdayStart = .now
			effectStarted?(.birthday)
		}
		.task(id: birthdayStart) {
			guard birthdayStart != nil else { return }
			try? await Task.sleep(for: .seconds(Fireworks.duration(of: Fireworks.birthday) * Motion.timeScale))
			guard !Task.isCancelled else { return }
			birthdayStart = nil
		}
	}
}

/// One layer, faded in when its season comes and out when it goes. It's still drawn while it fades out.
private struct FadingLayer<Content: View>: View {
	let layer: SeasonalLayer
	let state: SeasonalState
	let isStill: Bool
	let content: (SeasonalState) -> Content
	@State private var last: SeasonalState?

	init(_ layer: SeasonalLayer, in state: SeasonalState, isStill: Bool, @ViewBuilder content: @escaping (SeasonalState) -> Content) {
		self.layer = layer
		self.state = state
		self.isStill = isStill
		self.content = content
	}

	private var isOn: Bool { state.layers.contains(layer) }

	var body: some View {
		ZStack {
			if let drawn = isOn ? state : isStill ? nil : last {
				content(drawn)
			}
		}
		.shown(isStill || isOn, .sheet)
		.onChange(of: state, initial: true) { _, state in
			if isOn { last = state }
		}
		.task(id: isOn) {
			guard !isOn, last != nil else { return }
			try? await Task.sleep(for: .seconds(Motion.sheet.duration * Motion.timeScale))
			if !Task.isCancelled { last = nil }
		}
	}
}

/// Plays the sparkle over January's title the first time it shows in an active
/// window while the New Year layer is on, once per New Year.
struct NewYearSparkle: View {
	/// The New Year's marker (`SeasonalState.marker(for: .newYear)`) while
	/// January's title is the one starting, else `nil`.
	let marker: String?
	var isPreview = false
	var isStill: Bool?
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@AppStorage("seasonal.januarySparkled", store: AppPreferences.store) private var sparkled = ""
	@AppStorage("seasonal.januarySparklePreviewed", store: AppPreferences.store) private var sparklePreviewed = ""
	@Environment(\.effectStarted) private var effectStarted
	@Environment(\.controlActiveState) private var activeState
	@Environment(\.launchCovers) private var isCovered
	@State private var start: Date?

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	private var due: String? {
		let running = SeasonalMotion.isRunning(reduceMotion: reduceMotion, isWindowActive: activeState != .inactive, isIdle: InputIdle.shared.isIdle)
		guard running, !isCovered, let marker, marker != (isPreview ? sparklePreviewed : sparkled) else { return nil }
		return marker
	}

	var body: some View {
		ZStack {
			if let start {
				TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
					let time = timeline.date.timeIntervalSince(start) / Motion.timeScale
					Canvas { context, size in
						for mark in Sparkle.marks(at: time, in: size, reduceMotion: reduceMotion) {
							var piece = context
							piece.opacity = mark.opacity
							let rect = CGRect(x: mark.point.x - mark.size / 2, y: mark.point.y - mark.size / 2, width: mark.size, height: mark.size)
							piece.fill(SparkShape().path(in: rect), with: .color(.brandSecondary))
						}
					}
				}
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.onAppear { InputIdle.shared.start() }
		.onChange(of: due, initial: true) { _, due in
			guard let due else { return }
			if isPreview { sparklePreviewed = due } else { sparkled = due }
			start = .now
			effectStarted?(.sparkle)
		}
		.task(id: start) {
			guard start != nil else { return }
			try? await Task.sleep(for: .seconds(Sparkle.duration * Motion.timeScale))
			start = nil
		}
	}
}

/// What sits on the lockup itself: the jack-o'-lantern coin on Halloween, the
/// snow settling on the coin in December, and under Reduce Motion the New Year spark.
/// The launch logo lands without them, so they fade in once it has.
struct SeasonalLockupMarks: View {
	let state: SeasonalState
	let coinDiameter: CGFloat
	var isStill: Bool?
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.launchCovers) private var isCovered

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	var body: some View {
		ZStack(alignment: .topLeading) {
			FadingLayer(.halloween, in: state, isStill: reduceMotion) { _ in
				JackOLanternCoin()
					.frame(width: coinDiameter, height: coinDiameter)
			}
			FadingLayer(.snow, in: state, isStill: reduceMotion) { state in
				SnowSettlingClock(marker: state.marker(for: .snow), isStill: isStill) { depth in
					SnowCapView(depth: depth)
				}
				.frame(width: coinDiameter + 2 * SnowCapView.room, height: coinDiameter + 2 * SnowCapView.room)
				.offset(x: -SnowCapView.room, y: -SnowCapView.room)
			}
			if reduceMotion, state.layers.contains(.newYear) {
				SparkShape()
					.fill(Color.brandSecondary)
					.frame(width: coinDiameter * 0.45, height: coinDiameter * 0.45)
					.offset(x: coinDiameter * 0.8, y: -coinDiameter * 0.2)
			}
		}
		.frame(width: coinDiameter, height: coinDiameter, alignment: .topLeading)
		.shown(reduceMotion || !isCovered, .sheet)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

/// A pumpkin-colored coin with a carved face, drawn over the lockup's coin.
struct JackOLanternCoin: View {
	var body: some View {
		Canvas { context, size in
			let rect = CGRect(origin: .zero, size: size)
			context.fill(Path(ellipseIn: rect), with: .color(.tone(.warning, .fill)))
			let unit = size.width / 10
			var face = Path()
			face.move(to: CGPoint(x: 2.6 * unit, y: 4.4 * unit))
			face.addLine(to: CGPoint(x: 3.6 * unit, y: 2.9 * unit))
			face.addLine(to: CGPoint(x: 4.4 * unit, y: 4.4 * unit))
			face.closeSubpath()
			face.move(to: CGPoint(x: 5.6 * unit, y: 4.4 * unit))
			face.addLine(to: CGPoint(x: 6.4 * unit, y: 2.9 * unit))
			face.addLine(to: CGPoint(x: 7.4 * unit, y: 4.4 * unit))
			face.closeSubpath()
			face.move(to: CGPoint(x: 2.4 * unit, y: 5.8 * unit))
			for step in 1...6 {
				face.addLine(to: CGPoint(x: (2.4 + Double(step) * 0.87) * unit, y: (step.isMultiple(of: 2) ? 5.8 : 7.0) * unit))
			}
			face.addLine(to: CGPoint(x: 5 * unit, y: 7.9 * unit))
			face.closeSubpath()
			context.fill(face, with: .color(.tone(.warning, .onFill)))
		}
	}
}

struct LeafShape: Shape {
	func path(in rect: CGRect) -> Path {
		var path = Path()
		path.move(to: CGPoint(x: rect.midX, y: rect.minY))
		path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY), control: CGPoint(x: rect.maxX + rect.width * 0.2, y: rect.midY))
		path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY), control: CGPoint(x: rect.minX - rect.width * 0.2, y: rect.midY))
		return path
	}
}

struct SparkShape: Shape {
	func path(in rect: CGRect) -> Path {
		var path = Path()
		let center = CGPoint(x: rect.midX, y: rect.midY)
		for point in 0..<8 {
			let angle = Double(point) / 8 * 2 * .pi - .pi / 2
			let radius = point.isMultiple(of: 2) ? rect.width / 2 : rect.width / 7
			let next = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
			if point == 0 { path.move(to: next) } else { path.addLine(to: next) }
		}
		path.closeSubpath()
		return path
	}
}

/// Reads the seasonal state for a window: the clock, the settings, and on the
/// budget's birthday its age from the core. It checks again each minute, so a
/// layer starts or ends on time.
struct SeasonalReader<Content: View>: View {
	let model: WorkspaceModel
	@ViewBuilder let content: (SeasonalState) -> Content
	@State private var state = SeasonalState.none
	@AppStorage(SeasonalSettings.enabledKey, store: AppPreferences.store) private var enabled = true
	@AppStorage(PretendDay.storageKey, store: AppPreferences.store) private var pretend = PretendDay.real.rawValue
	@AppStorage(SeasonalLayer.snow.storageKey, store: AppPreferences.store) private var snow = SeasonalSettings.defaultIsOn(.snow, region: Locale.current.region?.identifier)
	@AppStorage(SeasonalLayer.newYear.storageKey, store: AppPreferences.store) private var newYear = true
	@AppStorage(SeasonalLayer.autumnLeaves.storageKey, store: AppPreferences.store) private var leaves = true
	@AppStorage(SeasonalLayer.halloween.storageKey, store: AppPreferences.store) private var halloween = true
	@AppStorage(SeasonalLayer.budgetBirthday.storageKey, store: AppPreferences.store) private var birthday = true

	private var settings: [Bool] { [enabled, snow, newYear, leaves, halloween, birthday] }

	var body: some View {
		content(state)
			.task(id: "\(model.overview?.document.path() ?? "")\(settings)\(pretend)") {
				while !Task.isCancelled {
					let age = await model.report { try await $0.budgetAge(today: WorkspaceModel.today()) } ?? nil
					state = SeasonalState.resolve(budgetAge: age)
					try? await Task.sleep(for: .seconds(60))
				}
			}
	}
}
