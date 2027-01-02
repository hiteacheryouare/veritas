import SwiftUI

/// The check that comes with "All assigned": fine lines weave a ring, then the check draws inside it.
public struct WovenCheck: View {
	public static let length = Motion.Duration.assigned

	private let size: CGFloat
	private let ink: Color
	private let time: Double?

	/// `time` is how long it has been drawing; `nil` is the finished ring.
	public init(size: CGFloat, ink: Color, time: Double? = nil) {
		self.size = size
		self.ink = ink
		self.time = time
	}

	public var body: some View {
		Canvas { context, canvas in
			let grid = context.onGrid(canvas)
			let center = CGPoint(x: 32, y: 32)
			let time = time ?? Self.length
			let isSmall = size < 40
			let strands = Engraving.weave(center, radius: 26.5, sway: 4, waves: isSmall ? 12 : 18, strands: isSmall ? 3 : 4)
			for (index, strand) in strands.enumerated() {
				let drawn = Engraving.share(time, from: 0.08 * Double(index), over: 0.8)
				guard drawn > 0 else { continue }
				grid.stroke(strand.trimmedPath(from: 0, to: drawn), with: .color(ink.opacity(0.9)), style: StrokeStyle(lineWidth: isSmall ? 1.6 : 1.1, lineJoin: .round))
			}
			let inner = Engraving.share(time, from: 0.35, over: 0.5)
			if inner > 0 {
				grid.stroke(Engraving.circle(center, 19.5).trimmedPath(from: 0, to: inner), with: .color(ink), lineWidth: isSmall ? 1.8 : 1.3)
			}
			let check = Engraving.share(time, from: 0.75, over: 0.3)
			if check > 0 {
				let path = Path { path in
					path.move(to: CGPoint(x: 22.5, y: 33))
					path.addLine(to: CGPoint(x: 29.5, y: 40))
					path.addLine(to: CGPoint(x: 42, y: 25.5))
				}
				grid.stroke(path.trimmedPath(from: 0, to: check), with: .color(ink), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
			}
		}
		.frame(width: size, height: size)
		.accessibilityHidden(true)
	}
}
