import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

@MainActor
struct OnboardingViewTests {
	@Test func theHelloScreenSaysWhoItIsAndHowLongItTakes() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		let text = try DrawnText.texts(in: OnboardingView(flow: flow, chooseZip: {}), size: CGSize(width: 1028, height: 700)).joined(separator: " ")
		#expect(text.contains(OnboardingWords.Hello.title), "\(text)")
		#expect(text.contains("about five minutes"), "\(text)")
	}

	@Test func celebrationsAndNudgesHoldsTheHintReset() {
		let entries = SettingsCatalog.entries().filter { $0.group == .nudges }
		#expect(entries.map(\.title).contains("Reset all hints"))
	}
}
