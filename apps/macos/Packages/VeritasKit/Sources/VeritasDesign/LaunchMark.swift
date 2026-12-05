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
	/// One edge sweeps across the letters from the V, so they wipe in one after another.
	public static let wordmark: ClosedRange<Double> = 0.5...1

	/// Where the wipe's edge is, in the wordmark's own units: the V's left edge
	/// before the wipe starts, the s's right edge once it ends.
	public static func wipeEdge(_ progress: Double) -> CGFloat {
		let letters = BrandPath.wordmark.boundingRect
		return letters.minX + letters.width * stage(progress, wordmark)
	}

	/// The stretch of the clock over which the edge crosses one letter, V first.
	public static func letter(_ index: Int) -> ClosedRange<Double> {
		let letters = BrandPath.wordmark.boundingRect
		let glyph = BrandPath.glyphs[index].boundingRect
		func reaches(_ x: CGFloat) -> Double {
			let across = min(max((x - letters.minX) / letters.width, 0), 1)
			return wordmark.lowerBound + (wordmark.upperBound - wordmark.lowerBound) * curve.inverse.value(at: across)
		}
		return reaches(glyph.minX)...reaches(glyph.maxX)
	}

	/// Every later launch: the lockup fades up as it grows the last few percent, then holds.
	public static let appear: ClosedRange<Double> = 0...0.4

	/// How far one part is through its stretch, eased with `Easing.standard`.
	public static func stage(_ progress: Double, _ stretch: ClosedRange<Double>) -> Double {
		let local = min(max((progress - stretch.lowerBound) / (stretch.upperBound - stretch.lowerBound), 0), 1)
		return curve.value(at: local)
	}

	private static let curve: UnitCurve = {
		let points = Easing.standard.controlPoints
		return UnitCurve.bezier(startControlPoint: UnitPoint(x: points.x1, y: points.y1), endControlPoint: UnitPoint(x: points.x2, y: points.y2))
	}()
}

/// The horizontal lockup at a point in a launch clock. At `progress` 1 it
/// draws exactly what `VeritasLockup` draws.
public struct LaunchLockup: View, Animatable {
	public enum Style: Hashable, Sendable {
		/// Rings and $ drawn as strokes, then the wordmark wiped in from the V.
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
		BrandPath.dollar.fitted(BrandArtwork.coinViewBox, in: rect)
	}
}

/// The still wordmark under a mask whose edge sweeps from the V. The mask
/// only scales, so no outline is rebuilt as the clock runs.
private struct WipedWordmark: View {
	let progress: Double

	var body: some View {
		let box = BrandArtwork.wordmarkViewBox
		let shown = (LaunchClock.wipeEdge(progress) - box.minX) / box.width
		Wordmark()
			.mask(alignment: .leading) {
				Rectangle().scaleEffect(x: shown, y: 1, anchor: .leading)
			}
	}
}
