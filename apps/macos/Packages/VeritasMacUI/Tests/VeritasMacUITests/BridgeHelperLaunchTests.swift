import Foundation
import Testing
import VeritasKit
@testable import VeritasMacUI

struct BridgeHelperLaunchTests {
	@Test func theStubNamesTheInstalledAppsHelper() {
		let helper = LaunchEnvironment.bridgeHelper(isStub: true, sharesRealFolder: false)
		#expect(helper.path(percentEncoded: false) == "/Applications/Veritas.app/Contents/MacOS/veritas-mcp")
	}

	@Test func aRealLaunchNamesTheRunningAppsOwnHelper() {
		#expect(LaunchEnvironment.bridgeHelper(isStub: false, sharesRealFolder: false) == BridgeModel.bundledHelper)
		#expect(BridgeModel.bundledHelper == Bundle.main.bundleURL.appending(path: "Contents/MacOS/veritas-mcp"))
	}

	@Test func aStubSharingTheRealFolderNamesItsOwnHelper() {
		#expect(LaunchEnvironment.bridgeHelper(isStub: true, sharesRealFolder: true) == BridgeModel.bundledHelper)
	}
}
