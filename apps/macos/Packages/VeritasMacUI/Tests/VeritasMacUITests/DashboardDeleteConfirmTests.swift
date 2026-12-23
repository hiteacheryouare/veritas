import Testing
@testable import VeritasMacUI

struct DashboardDeleteConfirmTests {
	@Test func anEmptyDashboardSaysNothingAboutWidgets() {
		#expect(DashboardScreen.deleteMessage(widgets: 0) == nil)
	}

	@Test func oneWidgetIsSingular() {
		#expect(DashboardScreen.deleteMessage(widgets: 1) == "Its 1 widget goes with it.")
	}

	@Test func severalWidgetsArePlural() {
		#expect(DashboardScreen.deleteMessage(widgets: 2) == "Its 2 widgets go with it.")	}
}
