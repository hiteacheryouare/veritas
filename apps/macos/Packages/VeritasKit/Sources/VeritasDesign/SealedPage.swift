import SwiftUI

/// A saved statement's first page with a seal pressed into its corner. On screen only: the file never has the seal.
public struct SealedPage: View {
	public static let size = CGSize(width: 56, height: 73)
	static let seal: CGFloat = 27
	static let center = CGPoint(x: 39, y: 56)

	let picture: CGImage?
	let budget: String
	let year: String
	/// How long the seal has been coming down, for a picture of one moment. Unset, it runs on its own.
	let elapsed: Double?
	@State private var start: Date?
	@State private var isPressed = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	public init(picture: CGImage?, budget: String, year: String, elapsed: Double? = nil) {
		self.picture = picture
		self.budget = budget
		self.year = year
		self.elapsed = elapsed
	}

	public var body: some View {
		Group {
			if let elapsed {
				page(SealPress.frame(at: elapsed))
			} else if reduceMotion || isPressed {
				page(.pressed)
			} else {
				TimelineView(.animation) { timeline in
					page(SealPress.frame(at: start.map { timeline.date.timeIntervalSince($0) / Motion.timeScale } ?? 0))
				}
			}
		}
		.onAppear { start = .now }
		.task {
			try? await Task.sleep(for: .seconds(SealPress.duration * Motion.timeScale))
			isPressed = true
		}
		.accessibilityHidden(true)
	}

	private func page(_ frame: SealPress.Frame) -> some View {
		ZStack {
			Rectangle().fill(.surfacePaper)
			if let picture {
				Image(decorative: picture, scale: 1).resizable().interpolation(.high)
			}
			SealMark(budget: budget, year: year)
				.frame(width: Self.seal, height: Self.seal)
				.scaleEffect(frame.scale)
				.opacity(frame.opacity)
				.position(Self.center)
		}
		.frame(width: Self.size.width, height: Self.size.height)
		.clipShape(.rect(cornerRadius: Radius.bar))
		.overlay { RoundedRectangle(cornerRadius: Radius.bar).strokeBorder(.textPaper.opacity(0.14)) }
		.offset(y: frame.dip)
		.environment(\.colorScheme, .light)
	}
}

/// The seal coming down on the page, as a pure function of time.
enum SealPress {
	struct Frame: Equatable {
		let scale: Double
		let opacity: Double
		let dip: Double

		static let pressed = Frame(scale: 1, opacity: 1, dip: 0)
	}

	static let delay = 0.15
	static var duration: Double { delay + Motion.Duration.seal }

	static func frame(at time: Double) -> Frame {
		let share = min(max((time - delay) / Motion.Duration.seal, 0), 1)
		let down = ease(share / 0.5), back = ease((share - 0.5) / 0.5)
		return Frame(
			scale: share < 0.5 ? 1.45 - 0.5 * down : 0.95 + 0.05 * back,
			opacity: min(down, 1),
			dip: share < 0.3 ? 0 : share < 0.5 ? 1.6 * ease((share - 0.3) / 0.2) : 1.6 * (1 - back)
		)
	}

	private static func ease(_ share: Double) -> Double {
		1 - pow(1 - min(max(share, 0), 1), 2)
	}
}

/// A blind seal, pressed into paper with no ink: the budget's name around the dollar sign, and the year under it.
struct SealMark: View {
	static let longestName = 22

	let budget: String
	let year: String

	var body: some View {
		Canvas { context, size in
			let radius = min(size.width, size.height) / 2 * 0.95
			context.translateBy(x: size.width / 2, y: size.height / 2)
			context.rotate(by: .degrees(-8))
			let edge = Self.scallop(radius)
			context.drawLayer { shadow in
				shadow.translateBy(x: 0.03 * radius, y: 0.045 * radius)
				shadow.fill(edge, with: .color(.textPaper.opacity(0.38)))
			}
			context.drawLayer { light in
				light.translateBy(x: -0.03 * radius, y: -0.04 * radius)
				light.fill(edge, with: .color(.surfacePaper))
			}
			context.fill(edge, with: .color(.surfacePaper))
			context.fill(edge, with: .color(.textPaper.opacity(0.07)))
			for (offset, color) in [(CGPoint(x: -0.022, y: -0.03), Color.textPaper.opacity(0.5)), (CGPoint(x: 0.022, y: 0.03), .surfacePaper), (.zero, .textPaper.opacity(0.3))] {
				var layer = context
				layer.translateBy(x: offset.x * radius, y: offset.y * radius)
				drawMarks(radius, color, in: layer)
			}
		}
	}

	private func drawMarks(_ radius: CGFloat, _ color: Color, in context: GraphicsContext) {
		let name = Self.name(budget)
		for ring in name == nil ? [0.84] : [0.84, 0.56] {
			let reach = ring * radius
			context.stroke(Path(ellipseIn: CGRect(x: -reach, y: -reach, width: 2 * reach, height: 2 * reach)), with: .color(color), lineWidth: 0.035 * radius)
		}
		let side = (name == nil ? 1.3 : 1.04) * radius
		let dollar = BrandPath.dollar.fitted(BrandArtwork.coinViewBox, in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
		context.fill(dollar, with: .color(color))
		if let name { drawArc(name, radius, color, in: context) }
		guard !year.isEmpty, name != nil else { return }
		context.draw(Text(year).font(Self.font(0.17 * radius)).foregroundStyle(color), at: CGPoint(x: 0, y: 0.7 * radius))
	}

	private func drawArc(_ name: String, _ radius: CGFloat, _ color: Color, in context: GraphicsContext) {
		let reach = 0.7 * radius
		let letters = name.map { context.resolve(Text(String($0)).font(Self.font(0.19 * radius)).foregroundStyle(color)) }
		let widths = letters.map { $0.measure(in: CGSize(width: radius, height: radius)).width + 0.025 * radius }
		let whole = widths.reduce(0, +)
		let squeeze = min(1, 1.5 * .pi * reach / max(whole, 1))
		var angle = -whole * squeeze / reach / 2
		for (letter, width) in zip(letters, widths) {
			let step = width * squeeze / reach
			var spot = context
			spot.rotate(by: .radians(angle + step / 2))
			spot.draw(letter, at: CGPoint(x: 0, y: -reach))
			angle += step
		}
	}

	private static func font(_ size: CGFloat) -> Font { .system(size: size, weight: .bold) }

	static func name(_ budget: String) -> String? {
		let name = budget.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
		guard !name.isEmpty else { return nil }
		return name.count > longestName ? name.prefix(longestName - 1).trimmingCharacters(in: .whitespaces) + "…" : name
	}

	static func scallop(_ radius: CGFloat) -> Path {
		var path = Path()
		path.addLines((0..<144).map { step in
			let angle = Double(step) / 144 * 2 * .pi
			let reach = radius * (step.isMultiple(of: 2) ? 1 : 0.945)
			return CGPoint(x: reach * cos(angle), y: reach * sin(angle))
		})
		path.closeSubpath()
		return path
	}
}
