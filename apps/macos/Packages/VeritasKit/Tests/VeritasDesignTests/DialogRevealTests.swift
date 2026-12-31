import CoreGraphics
import Testing
@testable import VeritasDesign

struct DialogRevealTests {
	private func offset(of warning: ClosedRange<CGFloat>, from top: CGFloat, keeping field: ClosedRange<CGFloat>?) -> CGFloat {
		func frame(_ range: ClosedRange<CGFloat>) -> CGRect { CGRect(x: 0, y: range.lowerBound, width: 400, height: range.upperBound - range.lowerBound) }
		return DialogReveal.offset(of: frame(warning), from: CGRect(x: 0, y: top, width: 400, height: 300), keeping: field.map(frame))
	}

	@Test func aWarningBelowComesIntoViewWhenTheFieldStaysToo() {
		#expect(offset(of: 380...420, from: 0, keeping: 150...170) == 120 + Spacing.s3)
	}

	@Test func aWarningIsNeverAgainstTheFooter() {
		#expect(offset(of: 380...420, from: 0, keeping: nil) == 120 + Spacing.s3)
		#expect(offset(of: 260...298, from: 0, keeping: nil) == Spacing.s3 - 2, "nor when all of it already shows")
		#expect(offset(of: 100...140, from: 200, keeping: nil) == 100)
	}

	@Test func theFieldBeingTypedInStopsTheScroll() {
		#expect(offset(of: 700...740, from: 0, keeping: 150...170) == 150)
		#expect(offset(of: 700...740, from: 150, keeping: 150...170) == 150, "and coming back doesn't scroll further")
	}

	@Test func aWarningAboveStopsAtTheFieldToo() {
		#expect(offset(of: 0...40, from: 500, keeping: 700...720) == 420)
		#expect(offset(of: 460...480, from: 500, keeping: 700...720) == 460)
	}

	@Test func nothingMovesForAWarningInView() {
		#expect(offset(of: 100...140, from: 50, keeping: 200...220) == 50)
	}

	@Test func aWarningTallerThanTheDialogStartsAtItsTop() {
		#expect(offset(of: 200...600, from: 0, keeping: 250...270) == 200)
	}
}
