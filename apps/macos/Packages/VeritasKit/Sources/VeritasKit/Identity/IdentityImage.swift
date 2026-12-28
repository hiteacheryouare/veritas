import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns a picked file into the PNG the core stores for an account: at most
/// 128 by 128 pixels, 8-bit RGBA, and 128 KB. The core links no image
/// decoder, so the shell does the resizing and the core checks the result.
///
/// Nothing here touches the main actor. Callers run it on a background task.
public enum IdentityImage {
	public static let side = 128
	/// The core refuses a larger PNG.
	public static let maxOutputBytes = 128 * 1024
	/// What is read from disk or accepted in memory before any decoding.
	public static let maxInputBytes = 20 * 1024 * 1024
	/// Pixels the source may declare. A decode of more than this is refused
	/// before any pixel is read.
	public static let maxInputPixels = 64 * 1024 * 1024
	public static let maxInputSide = 20_000

	public enum Failure: Error, Equatable {
		case unreadable
		/// The file or data is over `maxInputBytes`.
		case fileTooLarge
		/// The image declares more than `maxInputSide` or `maxInputPixels`.
		case dimensionsTooLarge
		/// Even a tiny redraw didn't fit `maxOutputBytes`.
		case cannotShrink
		case encodingFailed
	}

	/// Whether a source of this size may be decoded.
	public static func acceptsDimensions(width: Int, height: Int) -> Bool {
		width > 0 && height > 0
			&& width <= maxInputSide && height <= maxInputSide
			&& width * height <= maxInputPixels
	}

	/// Reads a file after checking its size, so a huge file is never loaded.
	public static func png(fileAt file: URL) throws -> Data {
		try png(from: contents(of: file))
	}

	static func contents(of file: URL) throws -> Data {
		let scoped = file.startAccessingSecurityScopedResource()
		defer { if scoped { file.stopAccessingSecurityScopedResource() } }
		guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw Failure.unreadable }
		guard size <= maxInputBytes else { throw Failure.fileTooLarge }
		guard let data = try? Data(contentsOf: file) else { throw Failure.unreadable }
		return data
	}

	/// Scales down to fit `side` by `side`, keeping the aspect ratio and the
	/// image's orientation, and never scales up. The output is always 8-bit
	/// RGBA. If the PNG is over `maxOutputBytes` it is redrawn smaller until
	/// it fits.
	public static func png(from data: Data) throws -> Data {
		guard data.count <= maxInputBytes else { throw Failure.fileTooLarge }
		guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
			let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
			let width = properties[kCGImagePropertyPixelWidth] as? Int,
			let height = properties[kCGImagePropertyPixelHeight] as? Int
		else { throw Failure.unreadable }
		guard acceptsDimensions(width: width, height: height) else { throw Failure.dimensionsTooLarge }
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: side
		]
		guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
			throw Failure.unreadable
		}
		var longest = max(thumbnail.width, thumbnail.height)
		while longest >= 8 {
			let encoded = try encode(thumbnail, longestSide: longest)
			if encoded.count <= maxOutputBytes { return encoded }
			longest = longest * 4 / 5
		}
		throw Failure.cannotShrink
	}

	/// Redraws into an 8-bit sRGB RGBA bitmap whose longest side is
	/// `longestSide` (never above the source's), then encodes it as PNG.
	private static func encode(_ image: CGImage, longestSide: Int) throws -> Data {
		let scale = min(1, Double(longestSide) / Double(max(image.width, image.height)))
		let width = max(1, Int((Double(image.width) * scale).rounded()))
		let height = max(1, Int((Double(image.height) * scale).rounded()))
		guard let space = CGColorSpace(name: CGColorSpace.sRGB),
			let context = CGContext(
				data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)
		else { throw Failure.encodingFailed }
		context.interpolationQuality = .high
		context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
		guard let drawn = context.makeImage() else { throw Failure.encodingFailed }
		let output = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
			throw Failure.encodingFailed
		}
		CGImageDestinationAddImage(destination, drawn, nil)
		guard CGImageDestinationFinalize(destination) else { throw Failure.encodingFailed }
		return output as Data
	}

	/// Pixel size of a PNG, for tests and the preview.
	public static func pixelSize(of png: Data) -> (width: Int, height: Int)? {
		guard let source = CGImageSourceCreateWithData(png as CFData, nil),
			let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
			let width = properties[kCGImagePropertyPixelWidth] as? Int,
			let height = properties[kCGImagePropertyPixelHeight] as? Int
		else { return nil }
		return (width, height)
	}

	/// Bits per component of a PNG's first image, for tests.
	public static func bitDepth(of png: Data) -> Int? {
		guard let source = CGImageSourceCreateWithData(png as CFData, nil),
			let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
		else { return nil }
		return properties[kCGImagePropertyDepth] as? Int
	}
}
