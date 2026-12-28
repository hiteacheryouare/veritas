import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Where someone's picture sits behind a card (design/components.md, Use a picture). Distances are
/// in card widths, so the same crop fits any size of card. The picture always covers the card.
public struct CardPictureCrop: Equatable, Sendable {
	public static let zooms: ClosedRange<CGFloat> = 1...4
	/// The narrowest picture that still looks right on a card.
	public static let minimumWidth: CGFloat = 428
	static let output = CGSize(width: 1_284, height: 810)
	private static let cardHeight = output.height / output.width

	public let picture: CGSize
	/// How far down from the card's middle a centered picture's middle is, which is up.
	private let restingY: CGFloat
	public private(set) var zoom: CGFloat = 1
	public private(set) var offset = CGSize.zero

	/// `strip` is how much of the card's width the strip along the bottom is tall.
	public init(picture: CGSize, strip: CGFloat) {
		self.picture = picture
		restingY = -strip / 2
		center()
	}

	public var isTooSmall: Bool { crop(at: 1).width < Self.minimumWidth }

	/// The whole picture's size, in card widths.
	public var size: CGSize {
		let scale = zoom * max(1 / picture.width, Self.cardHeight / picture.height)
		return CGSize(width: picture.width * scale, height: picture.height * scale)
	}

	public mutating func center() {
		offset = CGSize(width: 0, height: restingY)
		clamp()
	}

	public mutating func move(by change: CGSize) {
		offset.width += change.width
		offset.height += change.height
		clamp()
	}

	/// What is in the middle of the card stays there.
	public mutating func zoom(to wanted: CGFloat) {
		let next = min(max(wanted, Self.zooms.lowerBound), Self.zooms.upperBound)
		offset.width *= next / zoom
		offset.height *= next / zoom
		zoom = next
		clamp()
	}

	private mutating func clamp() {
		let room = CGSize(width: max(0, (size.width - 1) / 2), height: max(0, (size.height - Self.cardHeight) / 2))
		offset.width = min(max(offset.width, -room.width), room.width)
		offset.height = min(max(offset.height, -room.height), room.height)
	}

	/// The part of the picture behind the card, in its own pixels from the top left.
	public var crop: CGRect {
		let part = crop(at: zoom)
		let pixels = picture.width / size.width
		return CGRect(
			x: (picture.width - part.width) / 2 - offset.width * pixels, y: (picture.height - part.height) / 2 - offset.height * pixels,
			width: part.width, height: part.height
		)
	}

	private func crop(at zoom: CGFloat) -> CGSize {
		let width = min(picture.width, picture.height / Self.cardHeight) / zoom
		return CGSize(width: width, height: width * Self.cardHeight)
	}
}

/// Reads a picked picture and writes the part a card shows, with nothing else from the file.
/// Nothing here touches the main actor.
public enum CardPictureFile {
	/// The core refuses a larger one.
	static let maxOutputBytes = 400 * 1_000
	/// Enough for a card at the closest zoom without holding a camera's whole picture.
	private static let maxSide = 4_096

	public static func read(_ file: URL) throws -> CGImage {
		try read(IdentityImage.contents(of: file))
	}

	/// The picture the right way up.
	public static func read(_ data: Data) throws -> CGImage {
		guard data.count <= IdentityImage.maxInputBytes else { throw IdentityImage.Failure.fileTooLarge }
		guard let source = CGImageSourceCreateWithData(data as CFData, nil),
			let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
			let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int
		else { throw IdentityImage.Failure.unreadable }
		guard IdentityImage.acceptsDimensions(width: width, height: height) else { throw IdentityImage.Failure.dimensionsTooLarge }
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxSide
		]
		guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw IdentityImage.Failure.unreadable }
		return image
	}

	public static func jpeg(of image: CGImage, crop: CardPictureCrop) throws -> Data {
		let part = crop.crop
		let width = min(CardPictureCrop.output.width, part.width.rounded(.down))
		let size = CGSize(width: width, height: min(CardPictureCrop.output.height, (width * CardPictureCrop.output.height / CardPictureCrop.output.width).rounded()))
		guard let space = CGColorSpace(name: CGColorSpace.sRGB),
			let context = CGContext(
				data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
				bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
			)
		else { throw IdentityImage.Failure.encodingFailed }
		// A JPEG has no see-through parts, so they turn white.
		context.setFillColor(gray: 1, alpha: 1)
		context.fill(CGRect(origin: .zero, size: size))
		context.interpolationQuality = .high
		let scale = size.width / part.width
		context.draw(image, in: CGRect(
			x: -part.minX * scale, y: size.height - (CGFloat(image.height) - part.minY) * scale,
			width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale
		))
		guard let drawn = context.makeImage() else { throw IdentityImage.Failure.encodingFailed }
		for quality in stride(from: 0.88, through: 0.2, by: -0.12) {
			let output = NSMutableData()
			guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { break }
			CGImageDestinationAddImage(destination, drawn, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
			guard CGImageDestinationFinalize(destination) else { break }
			if output.length <= maxOutputBytes { return output as Data }
		}
		throw IdentityImage.Failure.cannotShrink
	}
}
