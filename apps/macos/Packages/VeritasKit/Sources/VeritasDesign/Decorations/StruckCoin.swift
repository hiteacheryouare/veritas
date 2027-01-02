import SwiftUI

/// A coin's engraved face: a rim, reeds, beads and a field for what's struck on it.
struct CoinFace: View {
	let size: CGFloat
	let ink: Color
	let metal: Color

	var body: some View {
		Canvas { context, canvas in
			let grid = context.onGrid(canvas)
			let center = CGPoint(x: 32, y: 32)
			let isSmall = size < 56
			grid.fill(Engraving.circle(center, 31), with: .color(metal))
			grid.stroke(Engraving.circle(center, 30.5), with: .color(ink), lineWidth: isSmall ? 3 : 2)
			if isSmall {
				grid.stroke(Engraving.circle(center, 24.5), with: .color(ink.opacity(0.55)), lineWidth: 1.4)
			} else {
				grid.stroke(Engraving.reeds(center, from: 27.6, to: 29.6, count: 84), with: .color(ink.opacity(0.7)), lineWidth: 0.7)
				grid.stroke(Engraving.circle(center, 27.2), with: .color(ink), lineWidth: 0.8)
				grid.fill(Engraving.beads(center, radius: 25, size: 1.3, count: 52), with: .color(ink.opacity(0.85)))
				grid.stroke(Engraving.circle(center, 22.8), with: .color(ink), lineWidth: 0.8)
			}
		}
		.frame(width: size, height: size)
	}
}

/// A goal's medal: its icon struck on a coin in the color its ring closed in.
public struct GoalMedal<Icon: View>: View {
	private let size: CGFloat
	private let ink: Color
	private let metal: Color
	private let icon: (CGFloat) -> Icon

	/// `icon` is given the size to draw at.
	public init(size: CGFloat, ink: Color, metal: Color, @ViewBuilder icon: @escaping (CGFloat) -> Icon) {
		self.size = size
		self.ink = ink
		self.metal = metal
		self.icon = icon
	}

	public var body: some View {
		CoinFace(size: size, ink: ink, metal: metal)
			.overlay {
				icon(size * (size < 56 ? 0.42 : 0.36))
					.foregroundStyle(ink)
			}
			.accessibilityHidden(true)
	}
}

/// The ring closing and turning over to its medal, as a function of the time since it began.
public enum GoalStrike {
	public struct Frame: Equatable, Sendable {
		/// How much of the ring is drawn.
		public let fraction: Double
		/// How wide the turning coin is, 1 face on and 0 edge on.
		public let width: Double
		public let showsMedal: Bool
	}

	static let close = 0.34
	static let turn = 0.5
	public static let length = Motion.Duration.goalReached

	public static func frame(at time: Double, from start: Double) -> Frame {
		let start = min(max(start, 0), 1)
		let closing = 1 - pow(1 - min(max(time / close, 0), 1), 3)
		let turned = Engraving.share(time, from: close + 0.04, over: turn)
		return Frame(fraction: start + (1 - start) * closing, width: abs(cos(.pi * turned)), showsMedal: turned >= 0.5)
	}
}

/// A blank waiting to be struck, for a page with nothing on it yet.
public struct BlankCoin: View {
	private let size: CGFloat

	public init(size: CGFloat = 64) {
		self.size = size
	}

	public var body: some View {
		Canvas { context, canvas in
			let grid = context.onGrid(canvas)
			let center = CGPoint(x: 32, y: 32)
			grid.fill(Engraving.circle(center, 30.5), with: .color(.accentSoft))
			grid.stroke(Engraving.circle(center, 30.5), with: .color(.accent), lineWidth: 1.4)
			grid.stroke(Engraving.reeds(center, from: 27.8, to: 29.4, count: 72), with: .color(.accent.opacity(0.75)), lineWidth: 0.7)
			grid.stroke(Engraving.circle(center, 26.8), with: .color(.accent), lineWidth: 0.9)
			grid.stroke(Engraving.circle(center, 16.5), with: .color(.accent.opacity(0.75)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [2.6, 3.16]))
		}
		.frame(width: size, height: size)
		.accessibilityHidden(true)
	}
}
