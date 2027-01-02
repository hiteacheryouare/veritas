import AppKit
import Foundation
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

@MainActor
@Suite(.serialized)
struct LeakProbeTests {
	private func say(_ text: String) { print("PROBE \(text)"); fflush(stdout) }

	@discardableResult
	private func shell(_ command: String) -> String {
		let out = FileManager.default.temporaryDirectory.appending(path: "probe-\(UUID().uuidString)")
		let process = Process()
		process.executableURL = URL(filePath: "/bin/zsh")
		process.arguments = ["-c", "( \(command) ) > '\(out.path())' 2>&1"]
		try? process.run()
		process.waitUntilExit()
		defer { try? FileManager.default.removeItem(at: out) }
		return (try? String(contentsOf: out, encoding: .utf8)) ?? "no output"
	}

	private var closed: [NSWindow] { NSApp.windows.filter { !$0.isVisible && $0.contentView.map { String(describing: type(of: $0)).contains("NSHostingView") } == true } }

	private func accentChange() -> Double {
		let clock = ContinuousClock(), start = clock.now
		for choice in [AccentChoice.preset(.graphite), .default] {
			AccentSelection.shared.choice = choice
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
		return Double((clock.now - start) / .milliseconds(1)) / 1000
	}

	private func report(_ step: String, heap: Bool = false) async {
		try? await Task.sleep(for: .milliseconds(300))
		let (windows, hosts) = autoreleasepool {
			let all = InterestScreenshotTests.shown.allObjects
			return (all.filter { $0 is NSWindow }.count, all.filter { !($0 is NSWindow) }.count)
		}
		say("== \(step): interest windows alive \(windows), hosts alive \(hosts), app windows \(NSApp.windows.count), closed with a host \(closed.count), accent change \(accentChange())s")
		guard heap else { return }
		for line in shell("sudo -n heap \(getpid()) | grep -E 'NSWindow |KeyWindow |TakeoverWindow |WorkspaceModel |NSHostingView<' | awk '{print $1, $4}' | cut -c1-120").split(separator: "\n") { say("   heap \(line)") }
	}

	private func step(_ name: String, _ body: () async throws -> Void) async {
		do { try await body() } catch { say("   \(name) threw \(error)") }
		await report(name)
	}

	private func interest(_ after: String) async {
		await step("  interest after \(after)") { try await InterestScreenshotTests().anAccountsPage(scene: .waiting) }
	}

	@Test func whatKeepsClosedWindows() async throws {
		_ = NSApplication.shared
		await report("start", heap: true)
		await interest("nothing")
		let typed = TypedNumberTests()
		let steps: [(String, () async throws -> Void)] = [
			("howOftenAWhatIfRepeats", { try await typed.howOftenAWhatIfRepeats() }),
			("howOftenABillRepeats", { try await typed.howOftenABillRepeats() }),
			("aSplitsPercent", { try await typed.aSplitsPercent() }),
			("aWordStillInItsAddField", { try await typed.aWordStillInItsAddField() }),
			("aOneOffWithdrawalsTax", { try await typed.aOneOffWithdrawalsTax() }),
			("aYearTypedWithPauses", { try await typed.aYearTypedWithPauses() }),
			("theEarliestDayIsOffOnlyWhileADigitWaits", { try await typed.theEarliestDayIsOffOnlyWhileADigitWaits() }),
			("aDateTypedJustBeforeSave", { try await typed.aDateTypedJustBeforeSave(["1"], "2027-01-15") }),
			("aGoalsYearOfTwoDigits", { try await typed.aGoalsYearOfTwoDigits() }),
			("leavingWithHalfADateTyped click", { try await typed.leavingWithHalfADateTyped(true) }),
			("leavingWithHalfADateTyped esc", { try await typed.leavingWithHalfADateTyped(false) }),
			("aHighestAmountThatWentWithItsRow", { try await typed.aHighestAmountThatWentWithItsRow() }),
			("aClickAnywhereElseFinishesATypedDate", { try await typed.aClickAnywhereElseFinishesATypedDate() })
		]
		for (name, body) in steps {
			await step(name, body)
			await interest(name)
		}
		if let window = InterestScreenshotTests.shown.allObjects.compactMap({ $0 as? NSWindow }).last {
			let address = String(UInt(bitPattern: Unmanaged.passUnretained(window).toOpaque()), radix: 16)
			say("trace of a closed window \(window) host \(String(describing: window.contentView.map { type(of: $0) }).prefix(160))")
			for line in shell("sudo -n leaks \(getpid()) --trace=0x\(address) | cut -c1-260 | head -120").split(separator: "\n") { say("   \(line)") }
		}
		let other: [(String, () async throws -> Void)] = [
			("to budget", { try await ToBudgetCardTests().tb_1_2_thePopoverSaysWhatEachRowWouldDo() }),
			("account screenshots, payees", { try await AccountScreenshotTests().payees() }),
			("donut", { try DonutScreenshotTests().cardsAtTheirDashboardSizes() }),
			("accent caret", { try await AccentCaretTests().aFieldIsStyledAsItTakesTheKeysAndAgainWhenTheAccentChanges() })
		]
		for (name, body) in other { await step(name, body) }
		await report("other suites", heap: true)
		InterestScreenshotTests.detaches = true
		await interest("letting go of the content")
		InterestScreenshotTests.detaches = false
		let sample = Process()
		sample.executableURL = URL(filePath: "/usr/bin/sudo")
		sample.arguments = ["-n", "sample", "\(getpid())", "4", "-file", "/tmp/probe-sample.txt"]
		try sample.run()
		try await Task.sleep(for: .seconds(1))
		say("accent change while sampled \(accentChange())s")
		sample.waitUntilExit()
		for line in shell("sed -n '/^Call graph/,/^Total number/p' /tmp/probe-sample.txt | cut -c1-200 | awk 'NR<260'").split(separator: "\n") { say("  \(line)") }
		for case let window as NSWindow in InterestScreenshotTests.shown.allObjects { window.contentView = nil }
		await report("every closed window's content let go")
	}
}
