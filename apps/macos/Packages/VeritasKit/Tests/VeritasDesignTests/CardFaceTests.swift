import SwiftUI
import Testing
@testable import VeritasDesign

@MainActor
struct CardFaceTests {
	/// How far apart a drawn card's red, green and blue are, on average.
	private func colorfulness(isPutAway: Bool) throws -> Double {
		let face = CardFace(.design(id: "market", colorway: 0), strip: .art, isPutAway: isPutAway)
			.frame(width: 240)
			.environment(\.rendersOffscreen, true)
		let renderer = ImageRenderer(content: face)
		let image = try #require(renderer.cgImage)
		let (width, height) = (image.width, image.height)
		var bytes = [UInt8](repeating: 0, count: width * height * 4)
		let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
		let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
		context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
		let spreads = stride(from: 0, to: bytes.count, by: 4).map { at in
			Double(bytes[at..<(at + 3)].max()!) - Double(bytes[at..<(at + 3)].min()!)
		}
		return spreads.reduce(0, +) / Double(spreads.count)
	}

	@Test func aPutAwayCardsArtFades() throws {
		let (open, away) = (try colorfulness(isPutAway: false), try colorfulness(isPutAway: true))
		#expect(open > 20, "the art was drawn: \(open)")
		#expect(away < open * 0.6, "\(away) of \(open)")
	}
}
