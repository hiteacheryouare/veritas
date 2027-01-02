import SwiftUI

/// A perforated postage stamp worth the budget's age.
public struct PostageStamp: View {
	public static let length = Motion.Duration.postmark
	private static let grid = CGSize(width: 40, height: 48)

	private let age: Int
	private let height: CGFloat
	private let time: Double?

	public init(age: Int, height: CGFloat, time: Double? = nil) {
		self.age = age
		self.height = height
		self.time = time
	}

	public var body: some View {
		let press = time.map(Postmark.press(at:)) ?? (scale: 1, opacity: 1)
		Canvas { context, size in
			var grid = context
			let scale = size.height / Self.grid.height
			grid.scaleBy(x: scale, y: scale)
			let box = CGRect(origin: .zero, size: Self.grid)
			grid.fill(Self.perforated(box), with: .color(.surfacePaper))
			let field = box.insetBy(dx: 4.2, dy: 4.2)
			grid.fill(Path(field), with: .color(.accent))
			let middle = CGPoint(x: 20, y: 21)
			for strand in Engraving.weave(middle, radius: 12.6, sway: 1.8, waves: 14, strands: 3) {
				grid.stroke(strand, with: .color(.surfacePaper.opacity(0.75)), lineWidth: height < 40 ? 0.6 : 0.45)
			}
			let text = grid.resolve(Text(String(age)).font(.system(size: age > 9 ? 14 : 19, weight: .heavy, design: .rounded)).foregroundStyle(Color.surfacePaper))
			grid.draw(text, at: middle)
			for strand in Engraving.band(from: CGPoint(x: field.minX + 2, y: field.maxY - 4), width: field.width - 4, sway: 1.5, waves: 7, strands: 2) {
				grid.stroke(strand, with: .color(.surfacePaper.opacity(0.75)), lineWidth: 0.6)
			}
		}
		.frame(width: height * Self.grid.width / Self.grid.height, height: height)
		.environment(\.colorScheme, .light)
		.compositingGroup()
		.shadow(color: Color.shadow, radius: 1.5, y: 1)
		.rotationEffect(.degrees(5))
		.scaleEffect(press.scale)
		.opacity(press.opacity)
		.accessibilityHidden(true)
	}

	private static func perforated(_ box: CGRect) -> Path {
		var holes = Path()
		for step in 0...10 {
			let x = box.width * CGFloat(step) / 10
			holes.addPath(Engraving.circle(CGPoint(x: x, y: 0), 1.25))
			holes.addPath(Engraving.circle(CGPoint(x: x, y: box.height), 1.25))
		}
		for step in 0...12 {
			let y = box.height * CGFloat(step) / 12
			holes.addPath(Engraving.circle(CGPoint(x: 0, y: y), 1.25))
			holes.addPath(Engraving.circle(CGPoint(x: box.width, y: y), 1.25))
		}
		return Path(box).subtracting(holes)
	}
}
