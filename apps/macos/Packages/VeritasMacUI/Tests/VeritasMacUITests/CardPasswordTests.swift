import AppKit
import Combine
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// Saving, showing and copying a card's number in real dialogs on the real core. Every number is made up.
@MainActor
@Suite(.serialized)
struct CardPasswordTests {
	private static let password = "paper lantern owls"
	private static let number = "6006000011112222"

	@Test func savingTheFirstNumberSetsAPasswordOverTheFormAndThenSavesIt() async throws {
		try await withAllFeaturesBudget { workspace in
			let secrets = workspace.cardSecrets
			let form = CardFormModel(workspace: workspace, purpose: .add, kind: .gift) { _, _ in "coffee" }
			await form.load()
			form.name = "Corner Coffee"
			form.number.text = Self.number
			let window = TakeoverWindow {
				PresentedOnce(size: .medium) { CardFormSheet(model: form) }
					.asksForCardPassword(secrets)
			}
			defer { window.close() }
			try #require(await window.until { window.center.isActive })
			await window.settle(0.5)

			await window.press(.return)
			try #require(await window.until { secrets.dialog == .set }, "saving a number needs a password")
			await window.settle(0.5)
			await window.press(.escape)
			#expect(await window.until { secrets.dialog == nil })
			#expect(window.center.entries.count == 1 && form.number.text == Self.number, "closing it goes back to the form as it was")
			await window.settle(0.5)

			await window.press(.return)
			try #require(await window.until { secrets.dialog == .set })
			try await fill(window, "short", "short")
			await window.press(.return)
			#expect(await window.until { secrets.problem?.text == WalletFormWords.tooShort })
			await window.settle(0.3)
			try await window.type(Self.password)
			#expect(fields(in: window).first?.stringValue == Self.password, "the refused password was selected, so typing replaced it")
			try await fill(window, Self.password, "paper lantern owl")
			await window.press(.return)
			#expect(secrets.dialog == .set && !secrets.isWorking, "two passwords that differ aren't tried")
			try await fill(window, Self.password, Self.password)
			await window.press(.return)

			#expect(await window.until { !window.center.isActive }, "both dialogs go once the card is saved")
			let card = try #require(workspace.cards.cards.first { $0.name == "Corner Coffee" })
			#expect(secrets.has(.number, on: card.id) && !secrets.has(.pin, on: card.id))
		}
	}

	/// Someone presses Show and then Copy without moving the pointer.
	@Test(arguments: [16, 19, 30])
	func showingANumberMovesNoButton(digits: Int) async throws {
		try await withAllFeaturesBudget { workspace in
			let secrets = workspace.cardSecrets
			let form = CardFormModel(workspace: workspace, purpose: .add, kind: .gift) { _, _ in "coffee" }
			await form.load()
			form.name = "Corner Coffee"
			form.number.text = String(repeating: "0", count: digits)
			form.pin.text = "0000"
			let saving = Task { await form.save() }
			for _ in 0..<500 where secrets.dialog != .set { try await Task.sleep(for: .milliseconds(10)) }
			try #require(secrets.dialog == .set, "the save asks for a password")
			await secrets.set(Self.password)
			try #require(await saving.value != nil)
			let card = try #require(workspace.cards.cards.first { $0.name == "Corner Coffee" })
			let rows = VStack(spacing: 0) {
				PrivateRow(title: "Number", field: .number, cardID: card.id, workspace: workspace)
				PrivateRow(title: "PIN", field: .pin, cardID: card.id, workspace: workspace)
				Spacer(minLength: 0)
			}
			.frame(width: CardHeader.privateRowsWidth)
			.padding(.horizontal, Spacing.s4)
			let size = CGSize(width: CardHeader.privateRowsWidth + Spacing.s4 * 2, height: 160)
			let hidden = try copies(in: rows, size: size)
			await secrets.show(.number, on: card.id)
			let shown = try copies(in: rows, size: size)
			try #require(hidden.count == 2 && shown.count == 2)
			#expect(hidden[0] == shown[0], "the number's own Copy")
			if digits <= 19 { #expect(hidden[1] == shown[1], "the PIN's Copy, for any card number there is") }
		}
	}

	private func copies(in view: some View, size: CGSize) throws -> [CGRect] {
		try DrawnText.runs(in: view, size: size).filter { $0.text.hasSuffix(WalletFormWords.copy) }.map { run in
			CGRect(x: run.bounds.maxX.rounded(), y: run.bounds.midY.rounded(), width: 0, height: 0)
		}
	}

	@Test(arguments: CardDetailsLock.workspace + [CardDetailsLock.screenLocked])
	func leavingTheMacLocksTheCoreAndTakesTheDigitsAway(_ leaving: Notification.Name) async throws {
		try await withAllFeaturesBudget { workspace in
			let secrets = workspace.cardSecrets
			let form = CardFormModel(workspace: workspace, purpose: .add, kind: .gift) { _, _ in "coffee" }
			await form.load()
			form.name = "Corner Coffee"
			form.number.text = Self.number
			let (session, system) = (NotificationCenter(), NotificationCenter())
			let screenLocks = system.publisher(for: CardDetailsLock.screenLocked).eraseToAnyPublisher()
			let window = TakeoverWindow {
				Color.clear.asksForCardPassword(secrets, leaving: CardDetailsLock.leaving(workspace: session, screenLocks: screenLocks))
			}
			defer { window.close() }
			let saving = Task { await form.save() }
			try #require(await window.until { secrets.dialog == .set })
			await secrets.set(Self.password)
			try #require(await saving.value != nil)
			let card = try #require(workspace.cards.cards.first { $0.name == "Corner Coffee" })
			await secrets.show(.number, on: card.id)
			let row = PrivateRow(title: "Number", field: .number, cardID: card.id, workspace: workspace)
			let size = CGSize(width: 400, height: 60)
			try #require(try DrawnText.texts(in: row, size: size).joined().contains("6006"), "the digits are on screen")

			(leaving == CardDetailsLock.screenLocked ? system : session).post(name: leaving, object: nil)

			#expect(await window.until(10) { !secrets.isUnlocked && secrets.shown(.number, on: card.id) == nil })
			await #expect(throws: CardDetailsError.Locked) { try await workspace.session?.cardDetail(card.id, field: .number) }
			#expect(try !DrawnText.texts(in: row, size: size).joined().contains("6006"), "only dots are left")
		}
	}

	/// AppKit suspends these for an app in the background, which is where Veritas is when someone locks the Mac.
	@Test func aSystemNoticeArrivesInTheBackground() async throws {
		let center = DistributedNotificationCenter.default()
		let was = center.suspended
		defer { center.suspended = was }
		let name = Notification.Name("veritas.test.\(UUID().uuidString)")
		let notice = SystemNotice(name)
		var arrived = 0
		let listening = notice.arrivals.sink { _ in arrived += 1 }
		defer { listening.cancel() }
		center.suspended = true
		center.postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: false)
		for _ in 0..<1_000 where arrived == 0 { try await Task.sleep(for: .milliseconds(10)) }
		#expect(arrived == 1)
	}

	/// WAL-6.1: what's refused doesn't stay in the field either.
	@Test func theLastFourFieldShowsOnlyWhatWasKept() async throws {
		try await withAllFeaturesBudget { workspace in
			let form = CardFormModel(workspace: workspace, purpose: .add, kind: .credit) { _, _ in "coffee" }
			await form.load()
			form.typeLastFour("4417")
			let window = TakeoverWindow { PresentedOnce(size: .medium) { CardFormSheet(model: form) } }
			defer { window.close() }
			try #require(await window.until { window.center.isActive })
			try await window.waitForTextFocus()
			let field = try #require(TakeoverWindow.textField(in: window.host) { $0.stringValue == "4417" })
			let shown = { field.currentEditor()?.string ?? field.stringValue }
			let type = { (text: String, replacesAll: Bool) in
				try #require(await window.until { field.currentEditor() != nil || window.window.makeFirstResponder(field) && field.currentEditor() != nil })
				let editor = try #require(field.currentEditor() as? NSTextView)
				let end = NSRange(location: (editor.string as NSString).length, length: 0)
				editor.insertText(text, replacementRange: replacesAll ? NSRange(location: 0, length: end.location) : end)
			}

			try await type(Self.number, true)
			#expect(await window.until { form.refusedPaste && shown() == "4417" }, "the field shows \(shown().count) characters")
			#expect(form.lastFour == "4417")

			try await type("0077", true)
			#expect(await window.until { form.lastFour == "0077" && !form.refusedPaste })
			try await type("8", false)
			await window.settle()
			#expect(await window.until { shown() == "0077" }, "the field shows \(shown())")
			#expect(form.lastFour == "0077" && !form.refusedPaste)
		}
	}

	@Test func aCopiedNumberIsMarkedPrivateAndGoesAfterItsTime() async throws {
		let pasteboard = NSPasteboard.withUniqueName()
		defer { pasteboard.releaseGlobally() }
		let clipboard = PrivateClipboard(pasteboard: pasteboard, lifetime: .milliseconds(200))
		clipboard.copy(Self.number)
		#expect(pasteboard.string(forType: .string) == Self.number)
		#expect(pasteboard.types?.contains(PrivateClipboard.concealed) == true)
		try await Task.sleep(for: .milliseconds(800))
		#expect(pasteboard.string(forType: .string) == nil)
	}

	@Test func somethingCopiedSinceStays() async throws {
		let pasteboard = NSPasteboard.withUniqueName()
		defer { pasteboard.releaseGlobally() }
		let clipboard = PrivateClipboard(pasteboard: pasteboard, lifetime: .milliseconds(200))
		clipboard.copy(Self.number)
		pasteboard.clearContents()
		pasteboard.setString("a shopping list", forType: .string)
		try await Task.sleep(for: .milliseconds(800))
		clipboard.clear()
		#expect(pasteboard.string(forType: .string) == "a shopping list")
	}

	/// None until the password sheet is drawn, which comes after `secrets.dialog` says it's open.
	private func fields(in window: TakeoverWindow) -> [NSSecureTextField] {
		TakeoverWindow.views(in: window.host, of: NSSecureTextField.self).sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
	}

	private func fill(_ window: TakeoverWindow, _ texts: String...) async throws {
		for (index, text) in texts.enumerated() {
			try #require(await window.until { fields(in: window).count == texts.count })
			let field = fields(in: window)[index]
			try #require(await window.until { field.currentEditor() != nil || window.window.makeFirstResponder(field) && field.currentEditor() != nil })
			let editor = try #require(field.currentEditor() as? NSTextView)
			editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
			await window.settle()
		}
	}
}
