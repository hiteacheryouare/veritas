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

/// Snow: about twenty flakes, each falling through the header over `snowfall`.
enum Snow {
	struct Flake {
		let point: CGPoint
		let size: CGFloat
		let opacity: Double
	}

	static let count = 20
	/// The gap a flake keeps from text, and the band past it where it fades back in.
	static let clearance: CGFloat = 2
	static let fadeBand: CGFloat = 4

	/// Where every flake is `time` seconds in. Under Reduce Motion nothing falls.
	/// A flake near one of `text` fades out before it reaches the glyphs.
	static func flakes(at time: TimeInterval, in size: CGSize, reduceMotion: Bool, clearOf text: [CGRect] = []) -> [Flake] {
		guard !reduceMotion else { return [] }
		return (0..<count).compactMap { index in
			let start = SeasonalMotion.scatter(index, 1)
			let progress = (time / Motion.Duration.snowfall + start).truncatingRemainder(dividingBy: 1)
			let drift = 4 + 6 * SeasonalMotion.scatter(index, 2)
			let x = SeasonalMotion.scatter(index, 3) * size.width + sin((progress + start) * 2 * .pi) * drift
			let fade = progress > 0.85 ? (1 - progress) / 0.15 : 1
			let flake = Flake(point: CGPoint(x: x, y: progress * size.height), size: 2 + 3 * SeasonalMotion.scatter(index, 4), opacity: fade)
			let gap = text.map { gap(between: flake.frame, and: $0) }.min() ?? .infinity
			let opacity = flake.opacity * min(max((gap - clearance) / fadeBand, 0), 1)
			return opacity > 0 ? Flake(point: flake.point, size: flake.size, opacity: opacity) : nil
		}
	}

	private static func gap(between a: CGRect, and b: CGRect) -> CGFloat {
		let dx = max(b.minX - a.maxX, a.minX - b.maxX, 0)
		let dy = max(b.minY - a.maxY, a.minY - b.maxY, 0)
		return hypot(dx, dy)
	}
}

extension Snow.Flake {
	var frame: CGRect { CGRect(x: point.x, y: point.y, width: size, height: size) }
}

/// Leaves: six drift down once and rest on the header's bottom edge for the day.
enum Leaves {
	struct Leaf {
		let point: CGPoint
		let angle: Angle
		let tone: Tone
	}

	static let count = 6
	static let size: CGFloat = 9

	static func leaves(at time: TimeInterval, in area: CGSize, reduceMotion: Bool, hasFallen: Bool) -> [Leaf] {
		(0..<count).map { index in
			let delay = SeasonalMotion.scatter(index, 5) * 2
			let progress = reduceMotion || hasFallen ? 1 : min(max((time - delay) / Motion.Duration.snowfall, 0), 1)
			let restX = (Double(index) + 0.3 + 0.4 * SeasonalMotion.scatter(index, 6)) / Double(count) * area.width
			let sway = sin(progress * 3 * .pi) * 10 * (1 - progress)
			let y = -size + progress * (area.height - size / 2)
			let angle = Angle(degrees: 360 * (1 - progress) * SeasonalMotion.scatter(index, 7) + 30 * SeasonalMotion.scatter(index, 8) - 15)
			return Leaf(point: CGPoint(x: restX + sway, y: y), angle: angle, tone: index.isMultiple(of: 3) ? .danger : .warning)
		}
	}

	/// When the last leaf has landed, from the moment the first one lets go.
	static let landing = 2 + Motion.Duration.snowfall

	static func hasLanded(at time: TimeInterval) -> Bool {
		time >= landing
	}
}

/// Fireworks: one burst of three shells over `fireworks`, behind the lockup.
enum Fireworks {
	struct Spark {
		let point: CGPoint
		let opacity: Double
		let shell: Int
	}

	static let sparksPerShell = 14

	static func sparks(at time: TimeInterval, around center: CGPoint, reduceMotion: Bool) -> [Spark] {
		guard !reduceMotion, time < Motion.Duration.fireworks else { return [] }
		let shells = [(CGPoint(x: -34, y: -4), 0.0), (CGPoint(x: 30, y: -10), 0.35), (CGPoint(x: 4, y: 6), 0.7)]
		return shells.enumerated().flatMap { shell, entry -> [Spark] in
			let progress = (time - entry.1) / (Motion.Duration.fireworks - 0.7)
			guard progress > 0, progress < 1 else { return [] }
			let reach = 22 * (1 - pow(1 - progress, 3))
			return (0..<sparksPerShell).map { index in
				let angle = Double(index) / Double(sparksPerShell) * 2 * .pi
				let point = CGPoint(x: center.x + entry.0.x + cos(angle) * reach, y: center.y + entry.0.y + sin(angle) * reach + 6 * progress * progress)
				return Spark(point: point, opacity: 1 - progress, shell: shell)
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

/// The layers behind the sidebar header: snow, leaves, fireworks and the
/// birthday burst. Nothing here takes clicks or sits over text. Each one-time
/// effect starts its clock when it can first play (its layer on, the window
/// active, the person not idle), and records its event only once it has played.
struct SeasonalHeaderLayer: View {
	let state: SeasonalState
	/// Where the lockup draws inside the header, for the fireworks to center on.
	let lockupCenter: CGPoint
	/// Screenshots set this to draw the Reduce Motion form.
	var isStill: Bool?
	/// Where the header's text draws, for the snow to keep clear of.
	var textFrames: [CGRect] = []
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.controlActiveState) private var activeState
	@Environment(\.effectStarted) private var effectStarted
	@AppStorage("seasonal.leavesFell", store: AppPreferences.store) private var leavesFell = ""
	@AppStorage("seasonal.leavesPreviewed", store: AppPreferences.store) private var leavesPreviewed = ""
	@AppStorage("seasonal.fireworksShown", store: AppPreferences.store) private var fireworksShown = ""
	@AppStorage("seasonal.fireworksPreviewed", store: AppPreferences.store) private var fireworksPreviewed = ""
	@AppStorage("seasonal.birthdayShown", store: AppPreferences.store) private var birthdayShown = ""
	@AppStorage("seasonal.birthdayPreviewed", store: AppPreferences.store) private var birthdayPreviewed = ""
	@State private var leavesStart: Date?
	@State private var fireworksStart: Date?
	@State private var burst = 0

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	private var running: Bool {
		SeasonalMotion.isRunning(reduceMotion: reduceMotion, isWindowActive: activeState != .inactive, isIdle: InputIdle.shared.isIdle)
	}

	/// A preview records in its own slot, so it never uses up the real event.
	private func isDue(_ layer: SeasonalLayer, shown: String, previewed: String) -> Bool {
		state.marker(for: layer).map { $0 != (state.isPretend ? previewed : shown) } ?? false
	}

	private func due(_ layer: SeasonalLayer, shown: String, previewed: String) -> String? {
		guard running, isDue(layer, shown: shown, previewed: previewed) else { return nil }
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
			if state.layers.contains(.snow) {
				SnowField(color: .textTertiary, isStill: isStill, clearOf: textFrames)
			}
			if state.layers.contains(.autumnLeaves) {
				let hasFallen = !isDue(.autumnLeaves, shown: leavesFell, previewed: leavesPreviewed)
				TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running || hasFallen || leavesStart == nil)) { timeline in
					let time = leavesStart.map { timeline.date.timeIntervalSince($0) / Motion.timeScale } ?? 0
					Canvas { context, size in
						for leaf in Leaves.leaves(at: time, in: size, reduceMotion: reduceMotion, hasFallen: hasFallen) {
							var piece = context
							piece.translateBy(x: leaf.point.x, y: leaf.point.y)
							piece.rotate(by: leaf.angle)
							piece.fill(LeafShape().path(in: CGRect(x: -Leaves.size / 2, y: -Leaves.size / 2, width: Leaves.size, height: Leaves.size)), with: .color(.tone(leaf.tone, .fill)))
						}
					}
				}
			}
			if let fireworksStart {
				TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { timeline in
					let time = timeline.date.timeIntervalSince(fireworksStart) / Motion.timeScale
					Canvas { context, _ in
						let colors: [Color] = [.accent, .brandSecondary, .tone(.success, .fill)]
						for spark in Fireworks.sparks(at: time, around: lockupCenter, reduceMotion: reduceMotion) {
							var piece = context
							piece.opacity = spark.opacity
							piece.fill(Path(ellipseIn: CGRect(x: spark.point.x - 1.25, y: spark.point.y - 1.25, width: 2.5, height: 2.5)), with: .color(colors[spark.shell]))
						}
					}
				}
			}
			if state.layers.contains(.budgetBirthday) {
				ConfettiBurstView(trigger: burst, originY: lockupCenter.y, isStill: isStill)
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
			burst += 1
		}
	}
}

/// Falling snow that fills its frame: behind the sidebar header, and behind
/// Wrapped's figure in December.
struct SnowField: View {
	let color: Color
	var isStill: Bool?
	var clearOf: [CGRect] = []
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.controlActiveState) private var activeState

	var body: some View {
		let reduceMotion = isStill ?? systemReduceMotion
		let running = SeasonalMotion.isRunning(reduceMotion: reduceMotion, isWindowActive: activeState != .inactive, isIdle: InputIdle.shared.isIdle)
		TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { timeline in
			Canvas { context, size in
				let time = timeline.date.timeIntervalSinceReferenceDate / Motion.timeScale
				for flake in Snow.flakes(at: time, in: size, reduceMotion: reduceMotion, clearOf: clearOf) {
					var piece = context
					piece.opacity = flake.opacity
					piece.fill(Path(ellipseIn: flake.frame), with: .color(color))
				}
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.onAppear { InputIdle.shared.start() }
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
	@State private var start: Date?

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	private var due: String? {
		let running = SeasonalMotion.isRunning(reduceMotion: reduceMotion, isWindowActive: activeState != .inactive, isIdle: InputIdle.shared.isIdle)
		guard running, let marker, marker != (isPreview ? sparklePreviewed : sparkled) else { return nil }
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

/// What sits on the lockup itself: the jack-o'-lantern coin on Halloween,
/// and under Reduce Motion the still dusting of snow and the New Year spark.
struct SeasonalLockupMarks: View {
	let state: SeasonalState
	let coinDiameter: CGFloat
	var isStill: Bool?
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	var body: some View {
		ZStack(alignment: .topLeading) {
			if state.layers.contains(.halloween) {
				JackOLanternCoin()
					.frame(width: coinDiameter, height: coinDiameter)
			}
			if reduceMotion, state.layers.contains(.snow) {
				SnowCap()
					.fill(Color.surfaceRaised)
					.overlay(SnowCap().stroke(Color.edgeControl, lineWidth: 0.5))
					.frame(width: coinDiameter * 0.8, height: coinDiameter * 0.3)
					.offset(x: coinDiameter * 0.1, y: -coinDiameter * 0.08)
			}
			if reduceMotion, state.layers.contains(.newYear) {
				SparkShape()
					.fill(Color.brandSecondary)
					.frame(width: coinDiameter * 0.45, height: coinDiameter * 0.45)
					.offset(x: coinDiameter * 0.8, y: -coinDiameter * 0.2)
			}
		}
		.frame(width: coinDiameter, height: coinDiameter, alignment: .topLeading)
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

struct SnowCap: Shape {
	func path(in rect: CGRect) -> Path {
		var path = Path()
		path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
		path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.6))
		path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.3))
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
