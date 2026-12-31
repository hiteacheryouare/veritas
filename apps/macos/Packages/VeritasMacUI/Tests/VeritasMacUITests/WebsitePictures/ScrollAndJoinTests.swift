import CoreGraphics
import Testing

struct ScrollAndJoinTests {
	private static let (width, window, toolbar, footer) = (8, 100, 20, 10)
	private static var page: Range<Int> { toolbar..<(window - footer) }

	/// An image whose row `y` is the shade `shade(y)`; `nil` leaves it clear.
	private func image(height: Int, _ shade: (Int) -> Int?) throws -> CGImage {
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		let context = try #require(CGContext(
			data: nil, width: Self.width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
			space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		))
		let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
		for y in 0..<height {
			guard let shade = shade(y) else { continue }
			for x in 0..<Self.width {
				let at = y * context.bytesPerRow + x * 4
				(pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3]) = (UInt8(shade), UInt8(shade), UInt8(shade), 255)
			}
		}
		return try #require(context.makeImage())
	}

	private func shades(_ image: CGImage) throws -> [Int] {
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		let context = try #require(CGContext(
			data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
			space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		))
		context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
		let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
		return (0..<image.height).map { Int(pixels[$0 * context.bytesPerRow]) }
	}

	/// A window on a document of `length` rows: a toolbar over its top, a bar under it, and the document between.
	private func capture(of length: Int, scrolled: Int) throws -> ScrollAndJoin.Slice {
		let image = try image(height: Self.window) { y in
			if y < Self.toolbar { return 1 }
			if y >= Self.window - Self.footer { return 2 }
			return 10 + y - Self.toolbar + scrolled
		}
		return ScrollAndJoin.Slice(image: image, scrolled: scrolled)
	}

	@Test(arguments: [[0], [0, 70, 140], [0, 70, 85], [0, 1]])
	func slicesJoinIntoTheWholePage(_ offsets: [Int]) throws {
		let length = Self.page.count + offsets[offsets.count - 1]
		let slices = try offsets.map { try capture(of: length, scrolled: $0) }
		let joined = try #require(ScrollAndJoin.join(slices, page: Self.page))
		let expected = Array(repeating: 1, count: Self.toolbar) + (0..<length).map { 10 + $0 } + Array(repeating: 2, count: Self.footer)
		#expect(try shades(joined) == expected)
	}

	@Test func aScrollLongerThanThePageShowsLeavesAGap() throws {
		let slices = try [0, 71].map { try capture(of: 200, scrolled: $0) }
		#expect(ScrollAndJoin.join(slices, page: Self.page) == nil)
	}

	@Test func aWholeCaptureIsNotClipped() throws {
		let whole = try image(height: Self.window) { $0 }
		#expect(!ScrollAndJoin.isClipped(whole, height: Self.window, offScreen: [0..<0, 60..<Self.window]))
	}

	@Test func aShortCaptureIsClipped() throws {
		let short = try image(height: 60) { $0 }
		#expect(ScrollAndJoin.isClipped(short, height: Self.window, offScreen: []))
	}

	@Test(arguments: [nil, 0, 200] as [Int?])
	func anEmptyPartOffTheScreenIsClipped(_ fill: Int?) throws {
		let below = try image(height: Self.window) { $0 < 60 ? $0 : fill }
		#expect(ScrollAndJoin.isClipped(below, height: Self.window, offScreen: [0..<0, 60..<Self.window]))
		let above = try image(height: Self.window) { $0 < 30 ? fill : $0 }
		#expect(ScrollAndJoin.isClipped(above, height: Self.window, offScreen: [0..<30, Self.window..<Self.window]))
	}
}
