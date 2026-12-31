import CoreGraphics

/// The pixel work behind a tall page picture when `screencapture` draws only what's on the screen.
/// Rows are counted from the top of a capture, in pixels.
enum ScrollAndJoin {
	struct Slice {
		let image: CGImage
		/// How far the page had scrolled from its top.
		let scrolled: Int
	}

	/// Whether the capture of a window `height` tall lost part of it: it's short, or a part that was off
	/// the screen came back as one color, clear included.
	static func isClipped(_ image: CGImage, height: Int, offScreen: [Range<Int>]) -> Bool {
		image.height < height || offScreen.contains { isOneColor(image, rows: $0.clamped(to: 0..<image.height)) }
	}

	private static func isOneColor(_ image: CGImage, rows: Range<Int>) -> Bool {
		guard
			!rows.isEmpty,
			let band = image.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: image.width, height: rows.count)),
			let context = canvas(width: band.width, height: band.height, like: image)
		else { return false }
		context.draw(band, in: CGRect(x: 0, y: 0, width: band.width, height: band.height))
		guard let data = context.data else { return false }
		let pixels = data.bindMemory(to: UInt32.self, capacity: context.bytesPerRow / 4 * band.height)
		let rowLength = context.bytesPerRow / 4
		return (0..<band.height).allSatisfy { y in
			(0..<band.width).allSatisfy { x in pixels[y * rowLength + x] == pixels[0] }
		}
	}

	/// One image of the whole page. `page` is the rows of a capture where the page scrolls in clear view, so
	/// each later slice adds its new rows from there, and what's under them comes from the last slice.
	/// `nil` when two slices leave a gap between them or differ in size.
	static func join(_ slices: [Slice], page: Range<Int>) -> CGImage? {
		guard let first = slices.first, let last = slices.last,
			let context = canvas(width: first.image.width, height: first.image.height + last.scrolled, like: first.image)
		else { return nil }
		context.setBlendMode(.copy)
		var scrolled = first.scrolled
		for (index, slice) in slices.enumerated() {
			let from = index == 0 ? 0 : page.upperBound + scrolled - slice.scrolled
			let size = (width: first.image.width, height: first.image.height)
			guard
				slice.image.width == size.width, slice.image.height == size.height,
				index == 0 || from >= page.lowerBound,
				let rows = slice.image.cropping(to: CGRect(x: 0, y: from, width: size.width, height: size.height - from))
			else { return nil }
			context.draw(rows, in: CGRect(x: 0, y: context.height - slice.scrolled - size.height, width: size.width, height: rows.height))
			scrolled = slice.scrolled
		}
		return context.makeImage()
	}

	private static func canvas(width: Int, height: Int, like image: CGImage) -> CGContext? {
		guard let space = image.colorSpace.flatMap({ $0.model == .rgb ? $0 : nil }) ?? CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
		return CGContext(
			data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
			space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		)
	}
}
