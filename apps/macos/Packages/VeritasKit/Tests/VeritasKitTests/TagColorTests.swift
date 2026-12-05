import Testing
@testable import VeritasKit

struct TagColorTests {
	@Test func typedColorsAreSixHexDigitsWithOrWithoutTheHash() {
		#expect(TagColor.parse("ff6666") == "#FF6666")
		#expect(TagColor.parse(" #ff6666 ") == "#FF6666")
		#expect(TagColor.parse("#ff66") == nil)
		#expect(TagColor.parse("#gg6666") == nil)
		#expect(TagColor.parse("") == nil)
	}

	@Test func labelsTurnBlackOrWhiteLikeActuals() {
		#expect(TagColor.prefersDarkText(on: "#FFFF7F"))
		#expect(TagColor.prefersDarkText(on: "#FBC02D"))
		#expect(!TagColor.prefersDarkText(on: "#303F9F"))
		#expect(!TagColor.prefersDarkText(on: "#D32F2F"))
		#expect(!TagColor.prefersDarkText(on: "nonsense"))
	}

	@Test func everySwatchIsAValidDistinctColor() {
		for swatch in TagColor.swatches {
			#expect(TagColor.components(swatch) != nil, "\(swatch)")
		}
		#expect(Set(TagColor.swatches).count == TagColor.swatches.count)
	}

	@Test func theSwatchesAreActualsFullSetSoImportedColorsMatch() {
		#expect(TagColor.swatches.count == 40)
		#expect(TagColor.swatches.first == "#690CB0")
		#expect(TagColor.swatches.contains("#FF99FF"))
	}
}
