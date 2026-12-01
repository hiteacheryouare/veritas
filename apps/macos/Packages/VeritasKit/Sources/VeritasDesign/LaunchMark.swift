import SwiftUI

/// The launch logo's clocks (design/motion.md, launch). Each runs from 0 to 1
/// at an even pace (`Motion.launch`, `Motion.launchDrawOn`), and each part
/// eases in over its own stretch of it with `Easing.standard`.
public enum LaunchClock {
	/// The first launch on a Mac draws the coin, then wipes in the wordmark from the V.
	public static let outerRing: ClosedRange<Double> = 0...0.34
	public static let innerRing: ClosedRange<Double> = 0.12...0.42
	public static let dollarLine: ClosedRange<Double> = 0.26...0.56
	public static let dollarFill: ClosedRange<Double> = 0.48...0.64
	static let firstLetter = 0.5
	static let letterLength = 0.2

	/// One letter's wipe. They start one after another, the V first, and the last ends at 1.
	public static func letter(_ index: Int, of count: Int) -> ClosedRange<Double> {
		let gap = (1 - firstLetter - letterLength) / Double(max(count - 1, 1))
		let start = firstLetter + Double(index) * gap
		return start...(start + letterLength)
	}

	/// Every later launch: the lockup fades up as it grows the last few percent, then holds.
	public static let appear: ClosedRange<Double> = 0...0.4

	/// How far one part is through its stretch, eased with `Easing.standard`.
	public static func stage(_ progress: Double, _ stretch: ClosedRange<Double>) -> Double {
		let local = min(max((progress - stretch.lowerBound) / (stretch.upperBound - stretch.lowerBound), 0), 1)
		let points = Easing.standard.controlPoints
		let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: points.x1, y: points.y1), endControlPoint: UnitPoint(x: points.x2, y: points.y2))
		return curve.value(at: local)
	}
}

/// The horizontal lockup at a point in a launch clock. At `progress` 1 it
/// draws exactly what `VeritasLockup` draws.
public struct LaunchLockup: View, Animatable {
	public enum Style: Hashable, Sendable {
		/// Rings and $ drawn as strokes, then the wordmark wiped in letter by letter.
		case drawOn
		/// The still lockup fading up.
		case appear
	}

	public var style: Style
	public var progress: Double
	public var capHeight: CGFloat

	public init(style: Style, progress: Double, capHeight: CGFloat) {
		self.style = style
		self.progress = progress
		self.capHeight = capHeight
	}

	public nonisolated var animatableData: Double {
		get { progress }
		set { progress = newValue }
	}

	public var body: some View {
		switch style {
		case .drawOn:
			LockupFrame(capHeight: capHeight) { _ in
				DrawingCoin(progress: progress)
			} wordmark: {
				WipedWordmark(progress: progress)
			}
		case .appear:
			let shown = LaunchClock.stage(progress, LaunchClock.appear)
			VeritasLockup(capHeight: capHeight)
				.scaleEffect(0.96 + 0.04 * shown)
				.opacity(shown)
		}
	}
}

/// The full coin with its rings and the $'s outline drawn as far as the
/// clock has reached, and the $ filled in once its outline is done.
private struct DrawingCoin: View {
	let progress: Double

	var body: some View {
		GeometryReader { proxy in
			let scale = min(proxy.size.width, proxy.size.height) / BrandArtwork.coinViewBox.width
			let fill = LaunchClock.stage(progress, LaunchClock.dollarFill)
			ZStack {
				ring(BrandArtwork.outerRing, drawn: LaunchClock.stage(progress, LaunchClock.outerRing), scale: scale)
				ring(BrandArtwork.innerRing, drawn: LaunchClock.stage(progress, LaunchClock.innerRing), scale: scale)
				DollarShape()
					.trim(from: 0, to: LaunchClock.stage(progress, LaunchClock.dollarLine))
					.stroke(style: StrokeStyle(lineWidth: scale, lineCap: .round, lineJoin: .round))
					.opacity(1 - fill)
				DollarShape()
					.opacity(fill)
			}
			.frame(width: proxy.size.width, height: proxy.size.height)
		}
	}

	private func ring(_ ring: (radius: CGFloat, width: CGFloat), drawn: Double, scale: CGFloat) -> some View {
		Circle()
			.trim(from: 0, to: drawn)
			.stroke(style: StrokeStyle(lineWidth: ring.width * scale, lineCap: drawn < 1 ? .round : .butt))
			.rotationEffect(.degrees(-90))
			.frame(width: ring.radius * 2 * scale, height: ring.radius * 2 * scale)
	}
}

private struct DollarShape: Shape {
	func path(in rect: CGRect) -> Path {
		Path(svg: BrandArtwork.dollar).fitted(BrandArtwork.coinViewBox, in: rect)
	}
}

/// The wordmark with each letter wiped in from its left edge on its own stretch of the clock.
private struct WipedWordmark: Shape {
	let progress: Double

	func path(in rect: CGRect) -> Path {
		let glyphs = BrandPath.glyphs
		var drawn = Path()
		for (index, glyph) in glyphs.enumerated() {
			let shown = LaunchClock.stage(progress, LaunchClock.letter(index, of: glyphs.count))
			guard shown > 0 else { continue }
			if shown >= 1 {
				drawn.addPath(glyph)
			} else {
				let box = glyph.boundingRect
				let edge = CGRect(x: box.minX, y: box.minY - 1, width: box.width * shown, height: box.height + 2)
				drawn.addPath(glyph.intersection(Path(edge)))
			}
		}
		return drawn.fitted(BrandArtwork.wordmarkViewBox, in: rect)
	}
}
