import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

/// The working strip and the undo toast share the bottom of the window, and neither covers the other.
@MainActor
struct WorkingStripTests {
	private func rows(of view: some View) throws -> ClosedRange<CGFloat> {
		let size = CGSize(width: 500, height: 200)
		let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .light))
		let image = try #require(renderer.cgImage)
		let bitmap = NSBitmapImageRep(cgImage: image)
		let solid = (0..<bitmap.pixelsHigh).filter { (bitmap.colorAt(x: bitmap.pixelsWide / 2, y: $0)?.alphaComponent ?? 0) > 0.95 }
		return CGFloat(try #require(solid.first))...CGFloat(try #require(solid.last) + 1)
	}

	@Test func aToastSitsWhereItAlwaysDidWithNoStrip() throws {
		let center = ToastCenter()
		center.show("Deleted the transaction, and something longer to be wide", icon: .deleted)
		let rows = try rows(of: ToastOverlay(center: center))
		#expect(abs(rows.upperBound - (200 - Spacing.s5)) <= 1)
		#expect(abs(rows.upperBound - rows.lowerBound - Size.controlLarge) <= 2)
	}

	@Test func aToastStandsClearOfTheStripUnderIt() throws {
		let center = ToastCenter()
		center.show("Deleted the transaction, and something longer to be wide", icon: .deleted)
		for stage in [WorkingStrip.Stage.working(fraction: nil), .working(fraction: 0.4), .saved(nil), .saved(SealedPage(picture: nil, budget: "Home", year: "2026"))] {
			let strip = WorkingStrip("Exporting Home Budget, a name long enough to be wide", stage: stage, action: .init("Cancel") {})
			let under = try rows(of: strip.padding(.bottom, Spacing.s5).frame(maxHeight: .infinity, alignment: .bottom))
			let toast = try rows(of: ToastOverlay(center: center, lift: under.upperBound - under.lowerBound + Spacing.s2))
			#expect(toast.upperBound <= under.lowerBound - Spacing.s1, "the toast ends at \(toast.upperBound) and the strip starts at \(under.lowerBound)")
		}
	}

	@Test func theSealComesDownOnceAndThePageDipsUnderIt() {
		#expect(SealPress.frame(at: 0).opacity == 0 && SealPress.frame(at: 0).scale == 1.45)
		let times = stride(from: 0, through: SealPress.duration, by: 0.01).map(SealPress.frame)
		#expect(times.map(\.scale).min().map { abs($0 - 0.95) < 0.01 } == true)
		#expect(times.map(\.dip).max().map { $0 > 1 && $0 <= 1.6 } == true)
		#expect(SealPress.frame(at: SealPress.duration) == .pressed && SealPress.frame(at: 60) == .pressed)
	}

	@Test func aLongNameIsCutToFitTheSealAndAnEmptyOneIsLeftOut() {
		#expect(SealMark.name("Home") == "HOME")
		#expect(SealMark.name("  ") == nil)
		#expect(SealMark.name("The Whole Extended Family Budget").map { $0.count <= SealMark.longestName && $0.hasSuffix("…") } == true)
	}

	@Test func aWaitOfUnknownSizeNeverReadsAsAnAmount() {
		let whole = RosetteLine().path(in: CGRect(x: 0, y: 0, width: 72, height: 72))
		#expect(whole.boundingRect.width > 65 && whole.boundingRect.width <= 72.01)
		for time in stride(from: 0.0, to: 2 * Motion.Duration.waitRosette, by: 0.7) {
			let place = WaitRosette.place(at: time)
			#expect((0..<1).contains(place))
		}
		#expect(WaitRosette.place(at: Motion.Duration.waitRosette) < 0.001, "it goes round and starts over")
		#expect(WaitRosette.travel < 0.1)
		#expect(WaitRosette.travels(nil, reduceMotion: false) && !WaitRosette.travels(nil, reduceMotion: true) && !WaitRosette.travels(0.5, reduceMotion: false))
	}
}
