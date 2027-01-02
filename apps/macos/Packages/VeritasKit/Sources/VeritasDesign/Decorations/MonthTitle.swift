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

/// A calendar page behind a month's title, its bottom corner turned up on the month's last day.
struct TurnedPage: View {
	private static let fold: CGFloat = 9

	var body: some View {
		Canvas { context, size in
			let fold = Self.fold
			let page = Path { path in
				path.addRoundedRect(in: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerSize: CGSize(width: 3, height: 3))
			}
			let corner = Path { path in
				path.move(to: CGPoint(x: size.width + 1, y: size.height - fold))
				path.addLine(to: CGPoint(x: size.width - fold, y: size.height + 1))
				path.addLine(to: CGPoint(x: size.width + 1, y: size.height + 1))
				path.closeSubpath()
			}
			let sheet = page.subtracting(corner)
			context.fill(sheet, with: .color(.surfaceRaised))
			context.stroke(sheet, with: .color(.edgeControl), lineWidth: 1)
			let flap = Path { path in
				path.move(to: CGPoint(x: size.width - 0.5, y: size.height - fold + 0.5))
				path.addLine(to: CGPoint(x: size.width - fold + 0.5, y: size.height - 0.5))
				path.addLine(to: CGPoint(x: size.width - fold - 0.5, y: size.height - fold - 1))
				path.closeSubpath()
			}
			var lifted = context
			lifted.addFilter(.shadow(color: .shadow, radius: 1.5, x: -0.5, y: -0.5))
			lifted.fill(flap, with: .color(.accent))
		}
		.accessibilityHidden(true)
	}
}
