import Foundation
import Testing

struct TestProcessDefaultsTests {
	@Test(arguments: ["NSAutoFillHeuristicsEnabled", "TSMLanguageIndicatorEnabled"])
	func remoteTextViewsAreOffInThisProcessAndNothingIsSaved(key: String) {
		#expect(UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)[key] as? Bool == false)
		let process = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
		#expect(UserDefaults.standard.persistentDomain(forName: process)?[key] == nil)
	}
}
