import SwiftUI
import VeritasDesign
import VeritasKit

/// December's snow: flakes in three depths drifting on one wind, where far
/// flakes are small, soft and slow and the four near ones are turning crystals.
/// Every position is a pure function of time, so a test can pin any frame.
enum Snow {
	enum Depth: Int, CaseIterable, Sendable {
		case far, mid, near

		/// Seconds to fall 100 pt.
		var period: Double {
			switch self {
			case .far: Motion.Duration.snowfallFar
			case .mid: Motion.Duration.snowfallMid
			case .near: Motion.Duration.snowfallNear
			}
		}

		var radius: ClosedRange<CGFloat> {
			switch self {
			case .far: 0.6...0.95
			case .mid: 1.05...1.5
			case .near: 1.8...2.4
			}
		}

		var opacity: ClosedRange<Double> {
			switch self {
			case .far: 0.42...0.56
			case .mid: 0.66...0.8
			case .near: 0.88...0.95
			}
		}

		var sway: ClosedRange<CGFloat> {
			switch self {
			case .far: 1.5...3
			case .mid: 2.5...4.5
			case .near: 4...7
			}
		}

		/// Sways per second.
		var swayRate: ClosedRange<Double> {
			switch self {
			case .far: 0.12...0.22
			case .mid: 0.15...0.28
			case .near: 0.18...0.32
			}
		}

		/// How much of the wind reaches this depth.
		var wind: CGFloat {
			switch self {
			case .far: 0.45
			case .mid: 0.75
			case .near: 1
			}
		}

		/// How far a flake's edge blurs past its core, as a share of its radius.
		var softness: CGFloat {
			switch self {
			case .far: 1.3
			case .mid: 0.8
			case .near: 0.5
			}
		}

		/// How many fall through the sidebar header.
		var headerCount: Int {
			switch self {
			case .far: 16
			case .mid: 10
			case .near: 4
			}
		}

		/// How many more a large area adds at most, such as Wrapped's spread.
		var extra: Int {
			switch self {
			case .far: 24
			case .mid: 4
			case .near: 2
			}
		}
	}

	struct Flake: Equatable {
		let index: Int
		let depth: Depth
		let point: CGPoint
		let radius: CGFloat
		let opacity: Double
		/// Near flakes are six-armed crystals that turn and tip as they fall.
		let isCrystal: Bool
		let rotation: Angle
		let tilt: CGFloat
	}

	static let headerArea: CGFloat = 252 * 80
	static let maximum = Depth.allCases.map { $0.headerCount + $0.extra }.reduce(0, +)
	/// Crystals are drawn larger than a dot of the same depth.
	static let crystalScale: CGFloat = 1.5
	/// The band past a text frame where a flake fades back up from `behindText`.
	static let fadeBand: CGFloat = 10
	/// What a flake keeps of its opacity while it passes behind text.
	static let behindText = 0.15
	/// Flakes enter this far above the top and leave this far below the bottom.
	static let margin: CGFloat = 8

	/// The header gets thirty; a larger area gets more far flakes, up to `maximum`.
	static func count(_ depth: Depth, in size: CGSize) -> Int {
		let growth = min(max((size.width * size.height / headerArea - 1) / 4, 0), 1)
		return depth.headerCount + Int((CGFloat(depth.extra) * growth).rounded())
	}

	/// The gust that moves the whole field sideways, in points. A sum of sines
	/// and a slow steady drift, so it never repeats on a visible beat.
	static func wind(at time: TimeInterval) -> CGFloat {
		18 * sin(2 * .pi * time / 31) + 7 * sin(2 * .pi * time / 11.3 + 1.7) + 2.2 * time
	}

	/// Every visible flake `time` seconds in. Under Reduce Motion nothing falls:
	/// the settled cap and drift are the still scene. A flake passing behind
	/// one of `text` dims to `behindText` instead of vanishing.
	static func flakes(at time: TimeInterval, in size: CGSize, reduceMotion: Bool, clearOf text: [CGRect] = []) -> [Flake] {
		guard !reduceMotion, size.width > 0, size.height > 0 else { return [] }
		var flakes: [Flake] = []
		for depth in Depth.allCases {
			for slot in 0..<count(depth, in: size) {
				let index = depth.rawValue * 100 + slot + 1
				if let flake = flake(index, depth, at: time, in: size, clearOf: text) { flakes.append(flake) }
			}
		}
		return flakes
	}

	private static func flake(_ index: Int, _ depth: Depth, at time: TimeInterval, in size: CGSize, clearOf text: [CGRect]) -> Flake? {
		let pick = { (salt: Int) in SeasonalMotion.scatter(index, salt) }
		let isCrystal = depth == .near
		let radius = lerp(depth.radius, pick(1)) * (isCrystal ? crystalScale : 1)
		let speed = 100 / depth.period * (0.8 + 0.4 * pick(2))
		let height = size.height + 2 * margin
		let y = (pick(3) * height + speed * time).truncatingRemainder(dividingBy: height) - margin
		let width = size.width + 24
		let sway = lerp(depth.sway, pick(5)) * sin(2 * .pi * lerp(depth.swayRate, pick(6)) * time + 2 * .pi * pick(7))
		var x = (pick(4) * width + wind(at: time - 3 * pick(13)) * depth.wind + sway).truncatingRemainder(dividingBy: width)
		if x < 0 { x += width }
		x -= 12
		let enter = smoothstep(-margin + 1, 3, y)
		let leave = 1 - smoothstep(size.height * 0.55, size.height, y)
		var opacity = lerp(depth.opacity, pick(8)) * enter * leave
		let bounds = CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
		if let gap = text.map({ gap(between: bounds, and: $0) }).min() {
			opacity *= behindText + (1 - behindText) * smoothstep(0, fadeBand, gap)
		}
		guard opacity > 0.01 else { return nil }
		let turn = (pick(9) > 0.5 ? 1 : -1) * (0.3 + 0.4 * pick(10)) * time
		return Flake(
			index: index, depth: depth, point: CGPoint(x: x, y: y), radius: radius, opacity: opacity, isCrystal: isCrystal,
			rotation: .radians(pick(11) * 2 * .pi + turn),
			tilt: 0.85 + 0.15 * cos(time * (0.8 + pick(12)))
		)
	}

	static func gap(between a: CGRect, and b: CGRect) -> CGFloat {
		let dx = max(b.minX - a.maxX, a.minX - b.maxX, 0)
		let dy = max(b.minY - a.maxY, a.minY - b.maxY, 0)
		return hypot(dx, dy)
	}

	/// A six-armed crystal around the origin, each arm with a pair of branches.
	static func crystal(radius: CGFloat) -> Path {
		var path = Path()
		for arm in 0..<6 {
			let angle = Double(arm) * .pi / 3
			let tip = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
			path.move(to: .zero)
			path.addLine(to: tip)
			let fork = CGPoint(x: tip.x * 0.55, y: tip.y * 0.55)
			for side in [-1.0, 1.0] {
				let branch = angle + side * .pi / 3
				path.move(to: fork)
				path.addLine(to: CGPoint(x: fork.x + cos(branch) * radius * 0.32, y: fork.y + sin(branch) * radius * 0.32))
			}
		}
		return path
	}
}

/// Snow that settles: a cap builds on the lockup's coin and a thin drift along
/// the header's bottom edge, quickly at first and then hardly at all. The clock
/// starts the first time snow runs that day, so reopening a window doesn't
/// reset it; under Reduce Motion the scene is already settled.
enum SnowSettling {
	static let storageKey = "seasonal.snowSettling"
	/// The thickest the drift gets along the header's edge.
	static let driftHeight: CGFloat = 3
	static let capThickness: ClosedRange<CGFloat> = 0.4...2.8

	static func depth(after elapsed: TimeInterval, reduceMotion: Bool) -> Double {
		reduceMotion ? 1 : 1 - exp(-max(elapsed, 0) / Motion.Duration.snowSettle)
	}

	/// The saved clock is `marker start`; a new day's marker starts a new clock.
	static func start(in saved: String, marker: String) -> Date? {
		guard saved.hasPrefix(marker + " "), let seconds = Double(saved.dropFirst(marker.count + 1)) else { return nil }
		return Date(timeIntervalSinceReferenceDate: seconds)
	}

	/// Six time constants in, the cap is within a quarter of a percent of full and stops redrawing.
	static let settledAfter = Motion.Duration.snowSettle * 6

	static func hasSettled(since start: Date) -> Bool {
		Date.now.timeIntervalSince(start) / Motion.timeScale > settledAfter
	}

	static func saved(marker: String, start: Date) -> String {
		"\(marker) \(start.timeIntervalSinceReferenceDate)"
	}

	/// Snow lying on the upper arc of a coin, thickest at the top.
	static func cap(on coin: CGRect, depth: Double) -> Path {
		let radius = coin.width / 2
		let center = CGPoint(x: coin.midX, y: coin.midY)
		let from = Double.pi * 1.16, to = Double.pi * 1.84
		let thickness = capThickness.lowerBound + (capThickness.upperBound - capThickness.lowerBound) * depth
		let steps = 20
		var path = Path()
		path.addArc(center: center, radius: radius - 0.25, startAngle: .radians(from), endAngle: .radians(to), clockwise: false)
		for step in stride(from: steps, through: 0, by: -1) {
			let share = Double(step) / Double(steps)
			let angle = from + (to - from) * share
			let bump = pow(sin(.pi * share), 0.7) * (1 + 0.12 * sin(share * 17 + 2))
			let reach = radius - 0.25 + thickness * bump
			path.addLine(to: CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach))
		}
		path.closeSubpath()
		return path
	}

	/// A low, uneven drift along the bottom of a `width`-wide strip ending at `bottom`.
	static func drift(width: CGFloat, bottom: CGFloat, depth: Double) -> Path {
		var path = Path()
		path.move(to: CGPoint(x: -1, y: bottom + 1))
		for x in stride(from: -1.0, through: width + 3, by: 3) {
			let swell = 0.55 + 0.45 * sin(x * 0.071 + 1.3) * sin(x * 0.023 + 0.4)
			path.addLine(to: CGPoint(x: x, y: bottom - depth * driftHeight * max(0, swell - 0.45) / 0.55))
		}
		path.addLine(to: CGPoint(x: width + 3, y: bottom + 1))
		path.closeSubpath()
		return path
	}
}

func lerp(_ range: ClosedRange<CGFloat>, _ share: Double) -> CGFloat {
	range.lowerBound + (range.upperBound - range.lowerBound) * share
}

func lerp(_ range: ClosedRange<Double>, _ share: Double) -> Double {
	range.lowerBound + (range.upperBound - range.lowerBound) * share
}

func smoothstep(_ from: CGFloat, _ to: CGFloat, _ value: CGFloat) -> CGFloat {
	let share = min(max((value - from) / (to - from), 0), 1)
	return share * share * (3 - 2 * share)
}

/// Falling snow that fills its frame: behind the sidebar header, and behind
/// Wrapped's figure in December. `edge` outlines each flake faintly, so white
/// snow still reads on a light surface.
struct SnowField: View {
	var flake: Color = .seasonalSnow
	var edge: Color = .seasonalSnowEdge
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
				let flakes = Snow.flakes(at: time, in: size, reduceMotion: reduceMotion, clearOf: clearOf)
				let hasEdge = edge.resolve(in: context.environment).opacity > 0
				var dots: [Snow.Depth: GraphicsContext.ResolvedImage] = [:]
				for depth in Snow.Depth.allCases {
					var dot = context.resolve(SnowSprite.image(softness: depth.softness))
					dot.shading = .color(flake)
					dots[depth] = dot
				}
				var halo = context.resolve(SnowSprite.image(softness: SnowSprite.haloSoftness))
				halo.shading = .color(edge)
				for flake in flakes {
					if flake.isCrystal {
						drawCrystal(flake, in: context, hasEdge: hasEdge)
					} else if let dot = dots[flake.depth] {
						var piece = context
						piece.opacity = flake.opacity
						let reach = flake.radius * (1 + flake.depth.softness)
						if hasEdge, flake.depth != .far {
							let size = reach * 2 * 1.1
							piece.draw(halo, in: CGRect(x: flake.point.x - size / 2, y: flake.point.y - size / 2 + 0.7, width: size, height: size))
						}
						piece.draw(dot, in: CGRect(x: flake.point.x - reach, y: flake.point.y - reach, width: 2 * reach, height: 2 * reach))
					}
				}
			}
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.onAppear { InputIdle.shared.start() }
	}

	private func drawCrystal(_ flake: Snow.Flake, in context: GraphicsContext, hasEdge: Bool) {
		var piece = context
		piece.opacity = flake.opacity
		piece.translateBy(x: flake.point.x, y: flake.point.y)
		piece.rotate(by: flake.rotation)
		piece.scaleBy(x: flake.tilt, y: 1)
		let path = Snow.crystal(radius: flake.radius * 1.6)
		if hasEdge {
			piece.addFilter(.shadow(color: edge, radius: 0.4, y: 0.5))
		}
		piece.stroke(path, with: .color(self.flake), style: StrokeStyle(lineWidth: 0.75, lineCap: .round))
	}
}

/// One soft dot, drawn once per softness and tinted per draw: a solid core
/// that fades out past `1 / (1 + softness)` of its radius. Drawing these is far
/// cheaper than a gradient fill per flake per frame.
@MainActor
enum SnowSprite {
	static let haloSoftness: CGFloat = 1.2
	private static let pixels = 64
	private static var cache: [CGFloat: Image] = [:]

	static func image(softness: CGFloat) -> Image {
		if let image = cache[softness] { return image }
		let made = render(softness: softness).map { Image(decorative: $0, scale: 1).renderingMode(.template) } ?? Image(systemName: "circle.fill")
		cache[softness] = made
		return made
	}

	private static func render(softness: CGFloat) -> CGImage? {
		let side = CGFloat(pixels)
		guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
			return nil
		}
		let core = 1 / (1 + softness)
		let locations: [CGFloat] = [0, core * 0.6, core, 1]
		let components: [CGFloat] = [1, 1, 1, 1, 1, 0.9, 1, 0]
		guard let gradient = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: components, locations: locations, count: 4) else { return nil }
		let center = CGPoint(x: side / 2, y: side / 2)
		context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: side / 2, options: [])
		return context.makeImage()
	}
}

/// The settled snow on the lockup's coin. It grows with the settling clock and
/// is simply there under Reduce Motion.
struct SnowCapView: View {
	/// Space around the coin for the cap to grow into, on every side.
	static let room: CGFloat = 4

	let depth: Double

	var body: some View {
		Canvas { context, size in
			let path = SnowSettling.cap(on: CGRect(origin: .zero, size: size).insetBy(dx: Self.room, dy: Self.room), depth: depth)
			var shadowed = context
			shadowed.addFilter(.shadow(color: .shadow, radius: 0.6, y: 0.4))
			shadowed.fill(path, with: .color(.seasonalSnow))
			context.stroke(path, with: .color(.seasonalSnowEdge), lineWidth: 0.5)
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

/// The thin drift along the header's bottom edge.
struct SnowDriftView: View {
	let depth: Double

	var body: some View {
		Canvas { context, size in
			let path = SnowSettling.drift(width: size.width, bottom: size.height, depth: depth)
			var shadowed = context
			shadowed.addFilter(.shadow(color: .shadow, radius: 0.5))
			shadowed.fill(path, with: .color(.seasonalSnow))
			context.stroke(path, with: .color(.seasonalSnowEdge), lineWidth: 0.5)
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

/// Reads the day's settling clock, starting it the first time snow runs, and
/// redraws while the snow is still settling.
struct SnowSettlingClock<Content: View>: View {
	let marker: String?
	let isStill: Bool?
	@ViewBuilder let content: (Double) -> Content
	@AppStorage(SnowSettling.storageKey, store: AppPreferences.store) private var saved = ""
	@State private var settledStart: Date?
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.controlActiveState) private var activeState

	private var reduceMotion: Bool { isStill ?? systemReduceMotion }

	var body: some View {
		let running = SeasonalMotion.isRunning(reduceMotion: reduceMotion, isWindowActive: activeState != .inactive, isIdle: InputIdle.shared.isIdle)
		let start = marker.flatMap { SnowSettling.start(in: saved, marker: $0) }
		let settled = start != nil && (settledStart == start || start.map(SnowSettling.hasSettled) == true)
		TimelineView(.animation(minimumInterval: 0.5, paused: !running || settled || start == nil)) { timeline in
			let elapsed = start.map { timeline.date.timeIntervalSince($0) / Motion.timeScale } ?? 0
			content(SnowSettling.depth(after: elapsed, reduceMotion: reduceMotion))
		}
		.task(id: start) {
			guard let start, !SnowSettling.hasSettled(since: start) else { return }
			try? await Task.sleep(for: .seconds(start.addingTimeInterval(SnowSettling.settledAfter * Motion.timeScale).timeIntervalSinceNow))
			if !Task.isCancelled { settledStart = start }
		}
		.onChange(of: running ? marker : nil, initial: true) { _, runningMarker in
			guard let runningMarker, SnowSettling.start(in: saved, marker: runningMarker) == nil else { return }
			saved = SnowSettling.saved(marker: runningMarker, start: .now)
		}
	}
}
