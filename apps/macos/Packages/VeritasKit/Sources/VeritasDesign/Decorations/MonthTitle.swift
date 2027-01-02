import SwiftUI

/// A month's title whose year rolls up from the year before, once. At rest it's plain text.
public struct YearRoll: View {
	public static let length = Motion.Duration.yearRollDelay + Motion.Duration.yearRoll

	private let title: String
	private let year: Int
	private let time: Double?

	public init(_ title: String, year: Int, time: Double?) {
		self.title = title
		self.year = year
		self.time = time
	}

	public var body: some View {
		if let time {
			let share = Engraving.share(time, from: Motion.Duration.yearRollDelay, over: Motion.Duration.yearRoll)
			if let digits = Self.changing(in: title, year: year) {
				ZStack {
					Text(Self.showing(title, digits, hidden: true))
					line(digits.old, digits.range, at: -share)
					line(title, digits.range, at: 1 - share)
				}
				.clipped()
			} else {
				Text(title).opacity(share)
			}
		} else {
			Text(title)
		}
	}

	private func line(_ text: String, _ range: Range<Int>, at place: Double) -> some View {
		Text(Self.showing(text, (text, range), hidden: false))
			.visualEffect { content, box in content.offset(y: box.size.height * place) }
	}

	/// The same title a year earlier, and the digits that differ. `nil` when the year isn't in plain digits.
	static func changing(in title: String, year: Int) -> (old: String, range: Range<Int>)? {
		let now = String(year), before = String(year - 1)
		guard now.count == before.count, let found = title.range(of: now, options: .backwards) else { return nil }
		guard let first = zip(now, before).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset else { return nil }
		let start = title.distance(from: title.startIndex, to: found.lowerBound)
		return (title.replacingCharacters(in: found, with: before), start + first..<start + now.count)
	}

	/// The whole line with only the changing digits drawn, or everything but them, so each layer keeps the title's spacing.
	private static func showing(_ text: String, _ digits: (old: String, range: Range<Int>), hidden: Bool) -> AttributedString {
		var line = AttributedString(text)
		let start = line.index(line.startIndex, offsetByCharacters: digits.range.lowerBound)
		let end = line.index(line.startIndex, offsetByCharacters: digits.range.upperBound)
		if hidden {
			line[start..<end].foregroundColor = .clear
		} else {
			line[line.startIndex..<start].foregroundColor = .clear
			line[end..<line.endIndex].foregroundColor = .clear
		}
		return line
	}
}

/// A calendar page behind a month's title, its bottom corner folded up on the month's last day, with the next page showing under it.
struct TurnedPage: View {
	private static let fold: CGFloat = 7.5

	var body: some View {
		Canvas { context, size in
			let page = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
			let right = CGPoint(x: page.maxX, y: page.maxY - Self.fold), bottom = CGPoint(x: page.maxX - Self.fold, y: page.maxY)
			let whole = Path(roundedRect: page, cornerRadius: 3)
			let corner = Path { path in
				path.addLines([right, CGPoint(x: page.maxX + 1, y: page.maxY + 1), bottom])
				path.closeSubpath()
			}
			let flap = Path { path in
				path.move(to: right)
				path.addLine(to: bottom)
				path.addQuadCurve(to: CGPoint(x: bottom.x - 0.6, y: right.y - 0.6), control: CGPoint(x: bottom.x + 0.9, y: bottom.y - Self.fold * 0.5))
				path.addQuadCurve(to: right, control: CGPoint(x: right.x - Self.fold * 0.5, y: right.y + 0.9))
			}
			context.fill(whole, with: .color(.surfaceRaised))
			context.stroke(whole, with: .color(.edgeControl), lineWidth: 1)
			context.fill(whole.intersection(corner), with: .color(.accent))
			var lifted = context
			lifted.addFilter(.shadow(color: .shadow, radius: 1.5, x: -0.5, y: -0.5))
			lifted.fill(flap, with: .color(.surfaceRaised))
			context.stroke(flap, with: .color(.edgeControl), lineWidth: 0.75)
		}
		.accessibilityHidden(true)
	}
}
