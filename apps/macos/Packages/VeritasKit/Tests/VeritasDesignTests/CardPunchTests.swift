import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

@MainActor
struct CardPunchTests {
	private struct Pixels {
		let width: Int, height: Int
		let bytes: [UInt8]

		func ink(_ x: Int, _ y: Int) -> CardInk {
			let at = (y * width + x) * 4
			return CardInk(red: Double(bytes[at]) / 255, green: Double(bytes[at + 1]) / 255, blue: Double(bytes[at + 2]) / 255)
		}

		/// The same card drawn twice can differ by a few levels of 255.
		func matches(_ other: Pixels) -> Bool {
			zip(bytes, other.bytes).allSatisfy { abs(Int($0) - Int($1)) <= 4 }
		}

		/// How far apart red, green and blue are, on average.
		var colorfulness: Double {
			let spreads = stride(from: 0, to: bytes.count, by: 4).map { Double(bytes[$0..<($0 + 3)].max()!) - Double(bytes[$0..<($0 + 3)].min()!) }
			return spreads.reduce(0, +) / Double(spreads.count)
		}
	}

	private static let width: CGFloat = 400
	private static let word = CGRect(x: width * 0.14, y: width / CardFace.shape * 0.24, width: width * 0.72, height: width / CardFace.shape * 0.52)

	private func draw(_ punch: CardPunch?, on art: CardArt = .design(id: "market", colorway: 0), isDark: Bool = false, isPutAway: Bool = false, holdsStill: Bool? = nil) throws -> Pixels {
		let face = CardFace(art, strip: .art, isPutAway: isPutAway, punch: punch)
			.frame(width: Self.width)
			.environment(\.colorScheme, isDark ? .dark : .light)
			.environment(\.rendersOffscreen, true)
			.environment(\.holdsStill, holdsStill)
		var drawn: CGImage?
		NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { drawn = ImageRenderer(content: face).cgImage }
		let image = try #require(drawn)
		var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
		context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
		return Pixels(width: image.width, height: image.height, bytes: bytes)
	}

	private func window(isDark: Bool) -> CardInk {
		let color = ColorToken.surfaceWindow.value(dark: isDark)
		return CardInk(red: color.red, green: color.green, blue: color.blue)
	}

	@Test(arguments: [false, true]) func theWindowShowsThroughEveryHole(isDark: Bool) throws {
		for isPutAway in [false, true] {
			let drawn = try draw(CardPunch("SPENT"), isDark: isDark, isPutAway: isPutAway)
			let (holes, pitch) = PunchedWord.holes("SPENT", in: Self.word)
			#expect(holes.count > 60, "the word was laid out")
			for hole in holes {
				let middle = drawn.ink(Int(hole.x), Int(hole.y)), between = drawn.ink(Int(hole.x), Int(Self.word.minY - pitch))
				#expect(middle.contrast(with: window(isDark: isDark)) < 1.05, "\(hole) is \(middle.hex)")
				#expect(middle.contrast(with: between) >= 4.5, "\(hole) on \(between.hex)")
			}
		}
	}

	@Test func aSpentCardLosesItsColor() throws {
		let (open, spent) = (try draw(nil).colorfulness, try draw(CardPunch("SPENT")).colorfulness)
		#expect(open > 20, "the art was drawn: \(open)")
		#expect(spent < open * 0.5, "\(spent) of \(open)")
	}

	@Test func reduceMotionShowsTheCardAlreadyPunched() throws {
		let (open, finished) = (try draw(nil), try draw(CardPunch("SPENT")))
		let later = Date.now + 60
		#expect(try draw(CardPunch("SPENT", start: later), holdsStill: true).matches(finished))
		#expect(try draw(CardPunch("SPENT", start: later), holdsStill: false).matches(open), "with motion on, it waits for its start")
		#expect(!open.matches(finished))
	}

	/// A light card once drained every added picture to the same flat color.
	@Test(arguments: [false, true]) func anAddedPictureKeepsItsLightAndDark(isDark: Bool) throws {
		func corner(_ gray: CGFloat) throws -> CardInk {
			let context = try #require(CGContext(data: nil, width: 856, height: 540, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
			context.setFillColor(CGColor(gray: gray, alpha: 1))
			context.fill(CGRect(x: 0, y: 0, width: 856, height: 540))
			let picture = CardArt.picture(key: "\(gray)", image: CardPicture(try #require(context.makeImage())))
			return try draw(CardPunch("SPENT"), on: picture, isDark: isDark).ink(200, 20)
		}
		let left = CardPunch.drained(nil, isDark: isDark)
		#expect(try corner(0).contrast(with: left.dark) < 1.05)
		#expect(try corner(1).contrast(with: left.light) < 1.05)
	}

	/// 4.5:1 is what text needs. A drained picture is never outside its two ends, so they stand for all of it.
	@Test func theWordReadsOnEveryCard() {
		for isDark in [false, true] {
			let window = window(isDark: isDark)
			func check(_ ground: CardInk?, _ card: String) {
				let left = CardPunch.drained(ground, isDark: isDark)
				let lowest = min(left.dark.contrast(with: window), left.light.contrast(with: window))
				#expect(lowest >= 4.5, "\(card), \(isDark ? "dark" : "light"): \(lowest)")
			}
			check(nil, "an added picture")
			for design in CardDesigns.all {
				for colorway in design.colorways.indices {
					check(CardArt.design(id: design.id, colorway: colorway).tints(isDark: isDark)?.ground, "\(design.id) \(colorway)")
				}
			}
		}
	}

	@Test func theWordStaysInsideItsSpace() {
		let area = CGRect(x: 0, y: 0, width: 187, height: 58)
		let (holes, pitch) = PunchedWord.holes("SPENT", in: area)
		#expect(holes.allSatisfy { area.insetBy(dx: pitch * 0.4, dy: pitch * 0.4).contains($0) })
	}
}
