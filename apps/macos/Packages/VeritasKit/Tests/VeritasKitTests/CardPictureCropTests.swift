import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import VeritasKit

struct CardPictureCropTests {
	private static let strip: CGFloat = 52 / 380

	private func covers(_ crop: CardPictureCrop) -> Bool {
		let whole = CGRect(origin: .zero, size: crop.picture).insetBy(dx: -0.01, dy: -0.01)
		return whole.contains(crop.crop)
	}

	@Test func thePictureAlwaysCoversTheCard() {
		for picture in [CGSize(width: 4_000, height: 3_000), CGSize(width: 900, height: 4_000), CGSize(width: 3_000, height: 700), CGSize(width: 1_284, height: 810)] {
			var crop = CardPictureCrop(picture: picture, strip: Self.strip)
			#expect(covers(crop) && crop.zoom == 1)
			for step in [CGSize(width: 9, height: 9), CGSize(width: -20, height: -20), CGSize(width: 0.1, height: -0.1)] {
				for zoom: CGFloat in [0.2, 1, 2.5, 9] {
					crop.zoom(to: zoom)
					crop.move(by: step)
					#expect(covers(crop), "\(picture) \(zoom) \(step)")
					#expect(CardPictureCrop.zooms.contains(crop.zoom))
				}
			}
		}
	}

	@Test func aTallPictureOpensCenteredAboveTheStrip() {
		let crop = CardPictureCrop(picture: CGSize(width: 1_000, height: 2_000), strip: Self.strip)
		#expect(abs(crop.crop.midY - 1_000 - 1_000 * Self.strip / 2) < 0.5, "the middle of the picture is in the middle of what shows")
		#expect(crop.crop.midX == 500)
	}

	@Test func zoomingKeepsWhatIsInTheMiddle() {
		var crop = CardPictureCrop(picture: CGSize(width: 3_000, height: 3_000), strip: Self.strip)
		crop.zoom(to: 2)
		crop.move(by: CGSize(width: 0.2, height: 0.1))
		let before = CGPoint(x: crop.crop.midX, y: crop.crop.midY)
		crop.zoom(to: 3)
		#expect(abs(crop.crop.midX - before.x) < 0.01 && abs(crop.crop.midY - before.y) < 0.01)
		crop.center()
		#expect(crop.zoom == 3 && crop.crop.midX == 1_500)
	}

	@Test func aPictureTooNarrowForACardIsRefused() {
		#expect(CardPictureCrop(picture: CGSize(width: 427, height: 900), strip: 0).isTooSmall)
		#expect(CardPictureCrop(picture: CGSize(width: 2_000, height: 200), strip: 0).isTooSmall)
		#expect(!CardPictureCrop(picture: CGSize(width: 428, height: 270), strip: 0).isTooSmall)
	}

	/// Four colored quarters, so a flip or a shift shows.
	private func quarters(_ width: Int, _ height: Int, noisy: Bool = false) throws -> CGImage {
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
		if noisy {
			var random = SystemRandomNumberGenerator()
			let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
			for at in 0..<(context.bytesPerRow * height) { bytes[at] = at % 4 == 3 ? 255 : UInt8.random(in: 0...255, using: &random) }
			return try #require(context.makeImage())
		}
		let (w, h) = (CGFloat(width) / 2, CGFloat(height) / 2)
		for (x, y, color) in [(0, h, CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)), (w, h, CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)), (0, 0, CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))] {
			context.setFillColor(color)
			context.fill(CGRect(x: x, y: y, width: w, height: h))
		}
		return try #require(context.makeImage())
	}

	private func color(_ jpeg: Data, _ x: CGFloat, _ y: CGFloat) throws -> [Int] {
		let image = try CardPictureFile.read(jpeg)
		let pixel = try #require(image.cropping(to: CGRect(x: CGFloat(image.width) * x, y: CGFloat(image.height) * y, width: 1, height: 1)))
		var bytes = [UInt8](repeating: 0, count: 4)
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		let context = try #require(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
		context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
		return bytes.prefix(3).map { $0 > 127 ? 1 : 0 }
	}

	@Test func whatIsSavedIsWhatTheCardShowedAndNothingElse() throws {
		let image = try quarters(2_568, 1_620)
		var crop = CardPictureCrop(picture: CGSize(width: 2_568, height: 1_620), strip: 0)
		let whole = try CardPictureFile.jpeg(of: image, crop: crop)
		#expect(try color(whole, 0.25, 0.25) == [1, 0, 0] && color(whole, 0.75, 0.25) == [0, 1, 0] && color(whole, 0.25, 0.75) == [0, 0, 1])
		#expect(try color(whole, 0.75, 0.75) == [1, 1, 1], "see-through turns white")
		#expect(IdentityImage.pixelSize(of: whole).map { $0 == (1_284, 810) } == true)

		crop.zoom(to: 2)
		crop.move(by: CGSize(width: 9, height: -9))
		let corner = try CardPictureFile.jpeg(of: image, crop: crop)
		#expect(try color(corner, 0.1, 0.9) == [0, 0, 1] && color(corner, 0.9, 0.1) == [0, 0, 1], "dragged right and up shows the bottom left")
		let source = try #require(CGImageSourceCreateWithData(corner as CFData, nil))
		let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
		#expect(properties[kCGImagePropertyGPSDictionary] == nil)
	}

	@Test func aBusyPictureStillFitsWhatTheCoreTakes() throws {
		let image = try quarters(1_400, 900, noisy: true)
		let saved = try CardPictureFile.jpeg(of: image, crop: CardPictureCrop(picture: CGSize(width: 1_400, height: 900), strip: 0))
		#expect(saved.count <= CardPictureFile.maxOutputBytes)
	}
}
