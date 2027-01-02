import AppKit
import SwiftUI
import Testing
import VeritasTestSupport
@testable import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// One press of Save, without a window: what it says, what a second press does, and what leaving does to it.
@MainActor
@Suite(.serialized, .processGlobals)
struct SavePressTests {
	@MainActor
	private final class Dialog {
		var press: SavePress
		var lines = LinesToRead(warnings: ["old": "An old warning."])
		var writes = 0
		var saved: [String?] = []
		var why: String?
		var gate: CheckedContinuation<Void, Never>?
		var said: [String] = []
		/// What the check finds.
		var found: LinesToRead?

		init(clock: any Clock<Duration>) {
			_ = NSApplication.shared
			press = SavePress(clock: clock)
			press.drew(lines)
		}

		var binding: Binding<SavePress> { Binding(get: { self.press }, set: { self.press = $0 }) }

		func pressSave(waits: Bool = false, whileWriting: Bool = false) {
			binding.save("Save", lines: { self.lines }, why: { self.why }) { read in
				if waits { await withCheckedContinuation { self.gate = $0 } }
				if let found = self.found { self.lines = found }
				guard !self.lines.stops(read) else { return false }
				self.writes += 1
				if whileWriting { await withCheckedContinuation { self.gate = $0 } }
				return true
			} then: { self.saved.append($0) }
		}

		func open() { gate?.resume(); gate = nil }
	}

	private func listening(on clock: any Clock<Duration> = ContinuousClock(), _ run: (Dialog) async throws -> Void) async throws {
		let dialog = Dialog(clock: clock), post = SelectionSpeech.post
		SelectionSpeech.post = { dialog.said.append($0) }
		defer { SelectionSpeech.post = post }
		try await run(dialog)
	}

	private func until(_ isDone: () -> Bool) async throws {
		for _ in 0..<500 where !isDone() { try await Task.sleep(for: .milliseconds(10)) }
		try #require(isDone())
	}

	private static let news = LinesToRead(warnings: ["old": "An old warning.", "new": "A new warning."])

	@Test func aStopSaysWhatIsNewAndThatNothingWasSaved() async throws {
		try await listening { dialog in
			dialog.found = Self.news
			dialog.pressSave()
			try await until { !dialog.press.isBusy }
			let line = SaveWords.stopped(.unread, on: "Save")
			#expect(dialog.writes == 0 && dialog.press.stopLine == line && dialog.said == ["A new warning. \(line)"])
			dialog.press.drew(dialog.lines)
			#expect(dialog.press.stopLine == line, "drawing what stopped it doesn't take the line away")
			dialog.found = nil
			dialog.pressSave()
			try await until { dialog.saved.count == 1 }
			#expect(dialog.writes == 1 && dialog.press.stopLine == nil && dialog.saved == [nil])
		}
	}

	@Test func theLineGoesWhenTheFormChangesAndIsLeftOutWhenTheDialogSaysWhy() async throws {
		try await listening { dialog in
			dialog.found = Self.news
			dialog.pressSave()
			try await until { !dialog.press.isBusy }
			dialog.press.drew(LinesToRead())
			#expect(dialog.press.stopLine == nil)
			dialog.press.drew(LinesToRead(warnings: ["old": "An old warning."]))
			dialog.why = "The balance changed."
			dialog.pressSave()
			try await until { !dialog.press.isBusy }
			#expect(dialog.press.stopLine == nil && dialog.said.last == "A new warning. The balance changed.")
			let count = dialog.said.count
			dialog.press.drew(LinesToRead())
			dialog.why = ""
			dialog.pressSave()
			try await until { !dialog.press.isBusy }
			#expect(dialog.press.stopLine == nil && dialog.said.count == count)
		}
	}

	@Test func aSecondPressDuringTheWaitDoesNothingAndTheButtonShowsIt() async throws {
		try await listening { dialog in
			dialog.pressSave(waits: true)
			#expect(dialog.press.isBusy && !dialog.press.isWaiting)
			dialog.pressSave(waits: true)
			try await until { dialog.press.isWaiting(on: "Save") }
			dialog.pressSave(waits: true)
			dialog.open()
			try await until { !dialog.saved.isEmpty }
			#expect(dialog.writes == 1 && dialog.saved.count == 1)
			dialog.pressSave()
			try await Task.sleep(for: .milliseconds(50))
			#expect(dialog.writes == 1, "the dialog is closing")
		}
	}

	@Test func aSpinnerInTheButtonStaysLongEnoughToSee() async throws {
		let clock = ManualClock()
		try await listening(on: clock) { dialog in
			try await spin(dialog, on: clock)
			dialog.open()
			try await until { dialog.writes == 1 }
			clock.advance(by: .seconds(Motion.Duration.busyMinimum) - .milliseconds(1))
			try await Task.sleep(for: .milliseconds(50))
			#expect(dialog.saved.isEmpty && dialog.press.isWaiting(on: "Save"))
			clock.advance(by: .milliseconds(1))
			try await until { dialog.saved.count == 1 }
			#expect(dialog.writes == 1)
		}
	}

	/// The line it stopped for can be on screen already, and the press after that one is theirs.
	@Test func aStopIsSaidWithoutWaitingForTheSpinner() async throws {
		let clock = ManualClock()
		try await listening(on: clock) { dialog in
			dialog.found = Self.news
			try await spin(dialog, on: clock)
			dialog.open()
			try await until { !dialog.press.isBusy }
			#expect(dialog.press.stopLine == SaveWords.stopped(.unread, on: "Save") && dialog.said.count == 1)
			#expect(dialog.press.isWaiting(on: "Save"), "the spinner still stays long enough to see")
			clock.advance(by: .seconds(Motion.Duration.busyMinimum))
			try await until { !dialog.press.isWaiting }
			#expect(dialog.writes == 0 && dialog.saved.isEmpty && dialog.said.count == 1)
		}
	}

	/// Presses Save and leaves it waiting, with its spinner just shown.
	private func spin(_ dialog: Dialog, on clock: ManualClock) async throws {
		dialog.pressSave(waits: true)
		try #require(await clock.untilSleeping(1))
		clock.advance(by: .seconds(Motion.Duration.readyGate))
		try await until { dialog.press.isWaiting(on: "Save") }
		try #require(await clock.untilSleeping(1))
	}

	@Test func somethingMissingIsSaidUntilItIsThereAndOnlyOnceOnScreen() async throws {
		try await listening { dialog in
			var needs = Self.news
			needs.missing = .init("Choose an envelope.")
			dialog.found = needs
			dialog.pressSave()
			try await until { !dialog.press.isBusy }
			#expect(dialog.writes == 0 && dialog.press.stopLine == "Choose an envelope." && dialog.said == ["A new warning. Choose an envelope."])
			dialog.press.drew(needs)
			#expect(dialog.press.stopLine != nil)
			dialog.press.drew(Self.news)
			#expect(dialog.press.stopLine == nil)

			needs.missing = .init("The amounts come to too much.", isShown: true)
			dialog.found = needs
			dialog.pressSave()
			try await until { !dialog.press.isBusy }
			#expect(dialog.writes == 0 && dialog.press.stopLine == nil && dialog.said.last == "The amounts come to too much.")
		}
	}

	/// A button that fills in our figure changes the form itself, which isn't the person's edit.
	@Test func aStopIsComparedWithWhatThePressItselfFilledIn() async throws {
		try await listening { dialog in
			dialog.lines = Self.news.typed("80.20")
			dialog.press.drew(dialog.lines)
			dialog.binding.save("Save", lines: { dialog.lines }) { read in
				dialog.lines = Self.news.typed("30.00")
				read.press?.follow(dialog.lines)
				return false
			} then: { dialog.saved.append($0) }
			try await until { !dialog.press.isBusy }
			#expect(dialog.press.stopLine == nil && dialog.said.allSatisfy(\.isEmpty), "\(dialog.press.stopLine ?? "")")
		}
	}

	@Test func leavingDuringTheWaitSavesNothingAndSaysNothing() async throws {
		try await listening { dialog in
			dialog.found = Self.news
			dialog.pressSave(waits: true)
			try await until { dialog.gate != nil }
			#expect(dialog.press.mayLeave())
			dialog.open()
			try await until { !dialog.press.isBusy }
			#expect(dialog.writes == 0 && dialog.saved.isEmpty && dialog.said.isEmpty && dialog.press.stopLine == nil)
		}
	}

	@Test func leavingWhileItWritesIsRefusedAndRemembered() async throws {
		try await listening { dialog in
			dialog.pressSave(waits: true)
			try await until { dialog.gate != nil }
			#expect(dialog.press.mayLeave() && !dialog.press.triedToLeave, "nothing is written yet")
			dialog.open()
			try await until { !dialog.press.isBusy }

			dialog.pressSave(whileWriting: true)
			try await until { dialog.gate != nil }
			#expect(!dialog.press.triedToLeave)
			#expect(!dialog.press.mayLeave() && dialog.press.triedToLeave)
			dialog.open()
			try await until { dialog.saved.count == 1 }
			#expect(dialog.writes == 1 && dialog.press.triedToLeave && dialog.press.mayLeave(), "it closes once it's written")
		}
	}

	/// Tab is AppKit's in a form and the budget's own in a budget cell.
	@Test func tabInAFormOnlyLeavesTheField() {
		_ = NSApplication.shared
		let field = AmountFieldModel(amount: 0, style: .commaDot, reader: CoreAmountReader()), control = NSTextField()
		field.type("12.50")
		var left = 0, exits: [AmountTextField.Exit] = []
		let form = AmountTextField.Coordinator(parent: AmountTextField(field: field, leaving: { left += 1 }))
		let cell = AmountTextField.Coordinator(parent: AmountTextField(field: field) { exits.append($0) })
		for tab in [#selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:))] {
			#expect(!form.control(control, textView: NSTextView(), doCommandBy: tab))
			#expect(cell.control(control, textView: NSTextView(), doCommandBy: tab))
		}
		#expect(left == 2 && exits == [.next, .previous] && field.text == "12.50")
	}

	@Test func escCancelsAFormWithNoCancelButtonAndReturnNeverDoes() {
		_ = NSApplication.shared
		let field = AmountFieldModel(amount: 0, style: .commaDot, reader: CoreAmountReader()), control = NSTextField()
		var cancelled = 0
		let form = AmountTextField.Coordinator(parent: AmountTextField(field: field, cancel: { cancelled += 1 }))
		for key in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:))] {
			#expect(!form.control(control, textView: NSTextView(), doCommandBy: key) && cancelled == 0)
		}
		#expect(form.control(control, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))) && cancelled == 1)
	}

	@Test func aDialogAsksBeforeEveryWayOut() {
		let center = TakeoverCenter(), id = UUID(), owner = NSObject()
		var isWriting = true, asked = 0, closed = 0
		func present() {
			center.present(.init(id: id, size: .small, content: { AnyView(EmptyView()) }, close: { closed += 1 }, onDismiss: nil, environment: EnvironmentValues()))
			center.leaving(id).ask(owner) {
				asked += 1
				return !isWriting
			}
		}
		present()
		let ways: [() -> Void] = [{ center.dismiss(id) }, { center.closeTop() }, { center.closeFromOutside(center.entries[0]) }]
		for leave in ways { leave() }
		#expect(asked == 3 && closed == 0, "it's writing, so it stays")
		isWriting = false
		for leave in ways { leave() }
		#expect(asked == 6 && closed == 3)
		center.remove(id)
		#expect(asked == 7, "a dialog its page takes down is left too")
	}
}
