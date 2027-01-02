import SwiftUI

/// A cancellation: the date around a ring (or beads, with no date to give), the words across it on a bridge, and wavy lines to the right.
/// Everything scales from `height`, the ring's diameter.
public struct Postmark: View {
	public static let length = Motion.Duration.postmark
	/// The whole mark's width for a ring one unit tall.
	public static let aspectRatio: CGFloat = 2.3

	private let words: String
	private let date: String?
	private let height: CGFloat
	private let ink: Color
	private let plate: Color
	private let time: Double?

	/// `plate` backs the words, for a postmark on a picture.
	public init(_ words: String, date: String? = nil, height: CGFloat, ink: Color, plate: Color = .clear, time: Double? = nil) {
		self.words = words
		self.date = date
		self.height = height
		self.ink = ink
		self.plate = plate
		self.time = time
	}

	public var body: some View {
		let press = time.map(Self.press(at:)) ?? (scale: 1, opacity: 1)
		Canvas { context, size in
			context.drawLayer { layer in draw(in: &layer, size: size) }
		}
		.frame(width: height * Self.aspectRatio, height: height * 1.04)
		.scaleEffect(press.scale)
		.opacity(press.opacity)
		.accessibilityHidden(true)
	}

	/// The stamp coming down: it lands small, then settles to size.
	static func press(at time: Double) -> (scale: CGFloat, opacity: Double) {
		let share = min(max(time / length, 0), 1)
		if share < 0.6 {
			let fall = share / 0.6
			return (1.3 - 0.33 * fall * fall, min(fall * 2.2, 1))
		}
		return (0.97 + 0.03 * (share - 0.6) / 0.4, 1)
	}

	private func draw(in context: inout GraphicsContext, size: CGSize) {
		let r = height / 2
		let center = CGPoint(x: size.width * 0.37, y: size.height / 2)
		let line = max(r * 0.05, 1)
		let shade = GraphicsContext.Shading.color(ink)

		context.stroke(Engraving.circle(center, r - line / 2), with: shade, lineWidth: line * 1.3)
		context.stroke(Engraving.circle(center, r * 0.66), with: shade, lineWidth: line * 0.7)
		if let date {
			arc(date.uppercased(), in: &context, center: center, radius: r * 0.81, size: r * 0.2)
		} else {
			for bead in -5...5 {
				context.fill(Engraving.circle(Engraving.at(center, r * 0.82, -.pi / 2 + Double(bead) * 0.19), r * 0.035), with: shade)
			}
		}
		star(in: &context, at: CGPoint(x: center.x, y: center.y + r * 0.8), radius: r * 0.09)

		for row in 0..<5 {
			let y = center.y + (CGFloat(row) - 2) * r * 0.34
			let edge = sqrt(max(r * r - pow(y - center.y, 2), 0))
			let start = center.x + edge + r * 0.12
			let wave = Path { path in
				for step in 0...60 {
					let share = CGFloat(step) / 60
					let point = CGPoint(x: start + (size.width - line - start) * share, y: y + r * 0.075 * sin(share * 2.5 * 2 * .pi))
					if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
				}
			}
			context.stroke(wave, with: shade, style: StrokeStyle(lineWidth: line * 1.05, lineCap: .round))
		}

		let text = context.resolve(Text(words).font(.system(size: r * 0.58, weight: .black)).kerning(r * 0.03).foregroundStyle(ink))
		let box = text.measure(in: CGSize(width: 10_000, height: 10_000))
		let bridge = CGRect(x: center.x - box.width / 2 - r * 0.14, y: center.y - r * 0.34, width: box.width + r * 0.28, height: r * 0.68)
		let edge = Path(roundedRect: bridge, cornerRadius: r * 0.05)
		var clear = context
		clear.blendMode = .destinationOut
		clear.fill(Path(roundedRect: bridge.insetBy(dx: -r * 0.06, dy: -r * 0.06), cornerRadius: r * 0.08), with: .color(.textPrimary))
		context.fill(edge, with: .color(plate))
		context.stroke(edge, with: shade, lineWidth: line * 1.3)
		context.draw(text, at: center)

		var worn = context
		worn.blendMode = .destinationOut
		var noise = SplitMix64(seed: 41)
		for _ in 0..<70 {
			let spot = CGPoint(x: noise.next() * size.width, y: noise.next() * size.height)
			worn.opacity = 0.25 + 0.45 * noise.next()
			worn.fill(Engraving.circle(spot, r * (0.008 + 0.018 * noise.next())), with: .color(.textPrimary))
		}
	}

	private func arc(_ text: String, in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, size: CGFloat) {
		let letters = text.map { context.resolve(Text(String($0)).font(.system(size: size, weight: .bold)).foregroundStyle(ink)) }
		let widths = letters.map { $0.measure(in: CGSize(width: 1000, height: 1000)).width + size * 0.12 }
		var angle = -widths.reduce(0, +) / radius / 2
		for (letter, width) in zip(letters, widths) {
			angle += width / radius / 2
			var turned = context
			turned.translateBy(x: center.x + radius * sin(angle), y: center.y - radius * cos(angle))
			turned.rotate(by: .radians(angle))
			turned.draw(letter, at: .zero)
			angle += width / radius / 2
		}
	}

	private func star(in context: inout GraphicsContext, at center: CGPoint, radius: CGFloat) {
		let path = Path { path in
			for point in 0..<10 {
				let spot = Engraving.at(center, point.isMultiple(of: 2) ? radius : radius * 0.42, Double(point) * .pi / 5 - .pi / 2)
				if point == 0 { path.move(to: spot) } else { path.addLine(to: spot) }
			}
			path.closeSubpath()
		}
		context.fill(path, with: .color(ink))
	}
}

/// A loan's last bill, postmarked. The paper is the same in light and dark.
public struct PaidOffBill: View {
	public static let length = Motion.Duration.billArrives + Postmark.length
	public static let size = CGSize(width: 216, height: 120)

	private let name: String
	private let words: String
	private let date: String
	private let time: Double?

	public init(name: String, words: String, date: String, time: Double? = nil) {
		self.name = name
		self.words = words
		self.date = date
		self.time = time
	}

	public var body: some View {
		let arrived = time.map { Engraving.share($0, from: 0, over: Motion.Duration.billArrives) } ?? 1
		let stamped = time.map { $0 - Motion.Duration.billArrives }
		paper
			.overlay(alignment: .bottomTrailing) {
				if (stamped ?? 0) >= 0 {
					Postmark(words, date: date, height: Self.size.height * 0.56, ink: .accent, time: stamped)
						.rotationEffect(.degrees(-7))
						.offset(x: -14, y: -12)
				}
			}
			.rotationEffect(.degrees(-3))
			.opacity(arrived)
			.offset(y: 10 * (1 - arrived))
			.environment(\.colorScheme, .light)
			.accessibilityHidden(true)
	}

	private var paper: some View {
		Canvas { context, size in
			let frame = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
			context.stroke(Path(frame), with: .color(.accent.opacity(0.55)), lineWidth: 0.8)
			for strand in Engraving.band(from: CGPoint(x: 6, y: size.height - 15), width: size.width - 12, sway: 5, waves: 17, strands: 4) {
				context.stroke(strand, with: .color(.accent.opacity(0.28)), lineWidth: 0.6)
			}
			let title = context.resolve(Text(name).font(.system(size: 15, weight: .semibold, design: .serif)).foregroundStyle(Color.textPaper))
			context.draw(title, in: CGRect(x: 16, y: 14, width: size.width - 32, height: 20))
			var rules = Path()
			for (y, end) in [(44.0, 0.52), (54, 0.4), (64, 0.46)] {
				rules.move(to: CGPoint(x: 16, y: y))
				rules.addLine(to: CGPoint(x: size.width * end, y: y))
			}
			context.stroke(rules, with: .color(.textPaper.opacity(0.22)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
		}
		.frame(width: Self.size.width, height: Self.size.height)
		.background(Color.surfacePaper.shadow(.drop(color: .shadow, radius: 5, y: 2)), in: .rect(cornerRadius: Radius.bar))
	}
}
