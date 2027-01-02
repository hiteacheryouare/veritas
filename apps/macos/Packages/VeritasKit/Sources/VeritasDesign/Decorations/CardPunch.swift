import SwiftUI

/// The word punched through a card with nothing left on it. The card's picture drains to one ink, then the holes go in, from `start` or already there.
public struct CardPunch: Equatable, Sendable {
	public static let length = Motion.Duration.postmark

	public let word: String
	public let start: Date?

	public init(_ word: String, start: Date? = nil) {
		self.word = word
		self.start = start
	}

	/// What's left of a picture once its color has run out, from its darkest part to its lightest.
	/// The holes show the window, so both ends stay on the far side of it.
	static func drained(_ ground: CardInk?, isDark: Bool) -> (dark: CardInk, light: CardInk) {
		let ground = ground?.oklch ?? (l: 0, c: 0.01, h: 285)
		let hue = ground.c < 0.012 ? 285 : ground.h, chroma = min(ground.c, 0.05)
		let (dark, light) = isDark ? (0.635, 0.83) : (0.38, 0.53)
		return (CardInk(l: dark, c: chroma, h: hue), CardInk(l: light, c: chroma, h: hue))
	}
}

struct DrainedArt: ViewModifier {
	let punch: CardPunch?
	let ground: CardInk?
	@Environment(\.colorScheme) private var scheme

	func body(content: Content) -> some View {
		if let punch {
			let left = CardPunch.drained(ground, isDark: scheme == .dark)
			PlayedOnce(from: punch.start, length: CardPunch.length) { time in
				let gone = time.map { Engraving.share($0, from: 0, over: CardPunch.length * 0.5) } ?? 1
				ZStack {
					if gone < 1 { content }
					Color(left.dark).overlay { Color(left.light).mask { content.compositingGroup().luminanceToAlpha() } }.opacity(gone)
				}
			}
		} else {
			content
		}
	}
}

struct PunchedArt: View {
	let punch: CardPunch

	var body: some View {
		GeometryReader { card in
			PlayedOnce(from: punch.start, length: CardPunch.length) { time in
				PunchedWord(
					word: punch.word,
					size: CGSize(width: card.size.width * 0.72, height: card.size.height * 0.52),
					share: time.map { Engraving.share($0, from: CardPunch.length * 0.3, over: CardPunch.length * 0.7) } ?? 1
				)
			}
			.position(x: card.size.width / 2, y: card.size.height / 2)
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

/// A word in round holes, the way banks cancelled notes and bonds.
struct PunchedWord: View {
	let word: String
	let size: CGSize
	/// How much of the word is punched, from its first letter.
	var share: Double = 1

	var body: some View {
		Canvas { context, size in
			let (holes, pitch) = Self.holes(word, in: CGRect(origin: .zero, size: size))
			let radius = pitch * 0.38
			for hole in holes where hole.x <= size.width * share {
				let path = Engraving.circle(hole, radius)
				context.stroke(Engraving.circle(CGPoint(x: hole.x, y: hole.y + radius * 0.22), radius * 1.08), with: .color(.textOnBrand.opacity(0.75)), lineWidth: radius * 0.24)
				context.fill(path, with: .color(.surfaceWindow))
				context.drawLayer { inside in
					inside.clip(to: path)
					inside.stroke(Engraving.circle(CGPoint(x: hole.x, y: hole.y + radius * 0.35), radius * 1.2), with: .color(.textPaper.opacity(0.55)), lineWidth: radius * 0.5)
				}
			}
		}
		.frame(width: size.width, height: size.height)
	}

	/// Each letter's strokes on a grid 4 wide and 6 tall, and how many holes each stroke takes. A word needs all its letters here.
	static let strokes: [Character: [(path: String, holes: Int)]] = [
		"S": [("M3.9 1C3.5 .3 2.8 0 2 0C.9 0 .1 .6 .1 1.5C.1 2.5 1 2.8 2 3C3.1 3.2 3.9 3.6 3.9 4.5C3.9 5.4 3.1 6 2 6C1.1 6 .4 5.7 0 5", 14)],
		"P": [("M0 0V6", 7), ("M0 0H2.3C3.3 0 3.9 .7 3.9 1.5C3.9 2.4 3.3 3 2.3 3H0", 9)],
		"E": [("M0 0V6", 7), ("M0 0H3.8", 5), ("M0 3H3", 4), ("M0 6H3.8", 5)],
		"N": [("M0 6V0", 7), ("M4 6V0", 7), ("M.85 1.28L3.15 4.72", 5)],
		"T": [("M0 0H4", 5), ("M2 0V6", 7)],
	]

	static func holes(_ word: String, in area: CGRect) -> (holes: [CGPoint], pitch: CGFloat) {
		let letters = word.compactMap { strokes[$0] }
		let wide = CGFloat(letters.count) * 4 + CGFloat(letters.count - 1) * 1.7
		let pitch = min(area.width / (wide + 1), area.height / 7)
		var holes: [CGPoint] = []
		for (index, letter) in letters.enumerated() {
			let left = area.midX - wide * pitch / 2 + CGFloat(index) * 5.7 * pitch, top = area.midY - 3 * pitch
			for stroke in letter {
				let path = Path(CardPathText.path(stroke.path))
				for hole in 0..<stroke.holes {
					let share = CGFloat(hole) / CGFloat(stroke.holes - 1)
					let spot = hole == 0 ? path.trimmedPath(from: 0, to: 0.001).boundingRect.origin : path.trimmedPath(from: 0, to: share).currentPoint ?? .zero
					let point = CGPoint(x: left + spot.x * pitch, y: top + spot.y * pitch)
					if !holes.contains(where: { hypot($0.x - point.x, $0.y - point.y) < pitch * 0.72 }) { holes.append(point) }
				}
			}
		}
		return (holes, pitch)
	}
}
