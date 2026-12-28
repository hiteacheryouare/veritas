import Foundation
import Testing
import VeritasTestSupport
@testable import VeritasMacUI

@Suite(.processGlobals)
struct StubClockLaunchTests {
	private func pinned(stub: String?, arguments: [String]) -> [String] {
		var days: [String] = []
		_ = launch(stub: stub, arguments: arguments) { days.append($0) }
		return days
	}

	private func launch(stub: String?, arguments: [String], pin: (String) -> Void = { _ in }) -> StubLaunch? {
		let name = TestDefaults.suite("veritas-stub-launch-test")
		let defaults = UserDefaults(suiteName: name)!
		defer { defaults.removePersistentDomain(forName: name) }
		if let stub { defaults.set(stub, forKey: "VeritasStub") }
		return StubLaunch.launch(defaults: defaults, arguments: arguments, pin: pin)
	}

	@Test func aStubLaunchWithTheFlagGetsThePinnedDay() {
		let stub = launch(stub: "open", arguments: ["Veritas", "-VeritasStub", "open", "-VeritasToday", "2026-11-15"])
		#expect(stub?.pinnedDay == "2026-11-15")
		#expect(pinned(stub: "open", arguments: ["Veritas", "-VeritasStub", "open", "-VeritasToday", "2026-11-15"]) == ["2026-11-15"])
	}

	@Test func aStubLaunchWithoutTheFlagIsNotPinned() {
		#expect(launch(stub: "open", arguments: ["Veritas", "-VeritasStub", "open"])?.pinnedDay == nil)
		#expect(launch(stub: "open", arguments: ["Veritas", "-VeritasToday"])?.pinnedDay == nil)
	}

	@Test func aLaunchWithoutTheStubIgnoresTheFlag() {
		#expect(pinned(stub: nil, arguments: ["Veritas", "-VeritasToday", "2026-11-15"]).isEmpty)
	}
}
