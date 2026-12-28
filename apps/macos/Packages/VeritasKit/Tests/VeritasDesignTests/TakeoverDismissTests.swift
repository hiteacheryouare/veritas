import SwiftUI
import Testing
@testable import VeritasDesign

@MainActor
struct TakeoverDismissTests {
	@Test func aDialogThatHasGoneClosesNothing() {
		let center = TakeoverCenter()
		var closed: [String] = []
		func entry(_ name: String) -> TakeoverCenter.Entry {
			.init(id: UUID(), size: .medium, content: { AnyView(EmptyView()) }, close: { closed.append(name) }, onDismiss: nil, environment: EnvironmentValues())
		}
		let (first, second) = (entry("first"), entry("second"))
		center.present(first)
		center.dismiss(first.id)
		#expect(closed == ["first"])

		center.remove(first.id)
		center.present(second)
		center.dismiss(first.id)
		#expect(closed == ["first"], "the first dialog's late save leaves the second open")
		center.dismiss(second.id)
		#expect(closed == ["first", "second"])
	}
}
