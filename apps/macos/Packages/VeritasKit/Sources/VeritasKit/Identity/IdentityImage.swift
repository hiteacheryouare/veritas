import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns a picked file into the PNG the core stores for an account: at most
/// 128 by 128 pixels. The core links no image decoder, so the shell does the
/// resizing and the core checks the result.
public enum IdentityImage {
	public static let side = 128

	public enum Failure: Error, Equatable {
		case unreadable
		case encodingFailed
	}

	/// Scales down to fit `side` by `side`, keeping the aspect ratio and the
	/// image's orientation. A smaller image is not scaled up.
	public static func png(from data: Data) throws -> Data {
		guard let source = CGImageSourceCreateWithData(data as CFData, nil),
			CGImageSourceGetCount(source) > 0
		else { throw Failure.unreadable }
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: side
		]
		guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
			throw Failure.unreadable
		}
		let output = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
			throw Failure.encodingFailed
		}
		CGImageDestinationAddImage(destination, image, nil)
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
}
