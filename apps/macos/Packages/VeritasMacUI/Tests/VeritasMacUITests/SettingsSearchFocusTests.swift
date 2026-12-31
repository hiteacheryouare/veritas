import AppKit
import SwiftUI
import Testing
import VeritasKit
@testable import VeritasMacUI

/// Ryan saw the search field flicker each time he picked a group in Settings:
/// the click gave focus to the card, and the card handed it back a moment later,
/// so the field's caret and ring went out and came back.
/// CI runs this in its own process: another suite's window that opens on a text
/// field takes the text editor SwiftUI shares between windows.
@MainActor
@Suite(.serialized, .processGlobals)
struct SettingsSearchFocusTests {
	@Test func pickingAGroupLeavesTheSearchFieldAlone() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.isSettingsShown = true
		let window = TakeoverWindow { PresentedOnce(size: .large) { SettingsPopup(model: workspace) } }
		defer { window.close() }
		try await window.waitForTextFocus()
		await window.settle(0.5)
		// The ring is gray until the first click makes the window active, so that one picks the group already showing.
		window.click(CGPoint(x: 220, y: 150))
		await window.settle(0.7)
		let editor = try #require(window.window.firstResponder)
		let field = searchFieldPixels(in: window)
		#expect(!field.isEmpty)
		var moves: [String] = []
		let watching = window.window.observe(\.firstResponder, options: [.old, .new]) { _, change in
			MainActor.assumeIsolated {
				moves.append("\(change.oldValue.map { String(describing: $0) } ?? "nil") to \(change.newValue.map { String(describing: $0) } ?? "nil")")
			}
		}
		defer { watching.invalidate() }

		for row in [1, 3, 2] {
			let page = contentPixels(in: window)
			window.click(CGPoint(x: 220, y: 150 + CGFloat(row) * 34))
			var redrawn = 0, most = 0
			let end = ContinuousClock.now + .milliseconds(700)
			while ContinuousClock.now < end {
				window.host.layoutSubtreeIfNeeded()
				let changed = changes(searchFieldPixels(in: window), field)
				if changed > Self.caret { redrawn += 1 }
				most = max(most, changed)
				try await Task.sleep(for: .milliseconds(8))
			}
			#expect(contentPixels(in: window) != page, "row \(row) opened its group")
			#expect(moves.isEmpty, "row \(row): the field kept its focus")
			#expect(window.window.firstResponder === editor)
			#expect(redrawn == 0, "row \(row): the field drew the same on every frame, its blinking caret aside: \(most) of \(field.count) bytes changed")
		}
		window.window.makeFirstResponder(nil)
		#expect(!moves.isEmpty, "a lost focus is recorded")
	}

	enum Screen: String, CaseIterable {
		case register = "Search payees, envelopes or notes"
		case payees = "Search payees"
		case banks = "Search banks"
		case settings = "Search settings"

		var identifier: String {
			switch self {
			case .register: "register.search"
			case .payees: "payees.search"
			case .banks: "identity.logo.search"
			case .settings: "settings.search"
			}
		}
	}

	/// The list filters as the person types; the field they're typing in keeps its focus and its ring.
	@Test(arguments: Screen.allCases, [false, true])
	func filteringLeavesTheSearchFieldAlone(_ screen: Screen, withAssistiveApp: Bool) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let account = try #require(workspace.overview?.accounts.first)
		let window = TakeoverWindow {
			switch screen {
			case .register: AccountRegisterScreen(workspace: workspace, accountID: account.id)
			case .payees: PayeesSheet(model: PayeesModel(workspace: workspace))
			case .banks: AccountIdentitySheet(model: AccountIdentityPickerModel(workspace: workspace, accountID: account.id), name: account.name)
			case .settings: PresentedOnce(size: .large) { SettingsPopup(model: workspace) }
			}
		}
		defer { window.close() }
		let find = { TakeoverWindow.textField(in: window.host) { $0.placeholderString == screen.rawValue } }
		try #require(await window.until { find() != nil }, "\(screen) has its search field")
		setAssistiveApp(withAssistiveApp)
		defer { setAssistiveApp(false) }
		if withAssistiveApp { _ = window.host.accessibilityHitTest(window.window.convertPoint(toScreen: CGPoint(x: window.host.bounds.midX, y: window.host.bounds.midY))) }
		await window.settle(0.5)
		try await window.focusField(screen.rawValue)
		let box = try #require(find()).convert(try #require(find()).bounds, to: window.host).insetBy(dx: -30, dy: -12)
		await window.settle(0.5)
		let editor = try #require(window.window.firstResponder)
		var moves = 0
		let watching = window.window.observe(\.firstResponder) { _, _ in MainActor.assumeIsolated { moves += 1 } }
		defer { watching.invalidate() }

		for letter in ["a", "r"] {
			try await window.type(letter)
			if withAssistiveApp { #expect(ConfirmButtonPressTests.element(screen.identifier, in: window.host) != nil, "the accessibility tree is built") }
			let field = pixels(at: box, in: window)
			#expect(!field.isEmpty)
			var most = 0
			let end = ContinuousClock.now + .milliseconds(700)
			while ContinuousClock.now < end {
				window.host.layoutSubtreeIfNeeded()
				most = max(most, changes(pixels(at: box, in: window), field))
				try await Task.sleep(for: .milliseconds(8))
			}
			#expect(most <= Self.caret, "\(screen): \(most) of \(field.count) bytes changed while it filtered")
			#expect(moves == 0, "\(screen): the field kept its focus")
			#expect(window.window.firstResponder === editor)
		}
	}

	/// What VoiceOver and other assistive apps turn on, so SwiftUI keeps its accessibility tree up to date.
	private func setAssistiveApp(_ isOn: Bool) {
		(NSApplication.shared as NSObject).perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: isOn as NSNumber, with: "AXEnhancedUserInterface")
	}

	/// More bytes than a caret changes as it blinks. The flicker changed over 5,000.
	private static let caret = 1_000

	private func changes(_ a: Data, _ b: Data) -> Int {
		zip(a, b).count { abs(Int($0) - Int($1)) > 8 }
	}

	/// The card is 800 by 540 in the middle of a 1000 by 700 window; its search field is at the top left.
	private func searchFieldPixels(in window: TakeoverWindow) -> Data { pixels(CGRect(x: 100, y: 80, width: 252, height: 48), in: window) }

	private func contentPixels(in window: TakeoverWindow) -> Data { pixels(CGRect(x: 360, y: 80, width: 500, height: 540), in: window) }

	private func pixels(_ rect: CGRect, in window: TakeoverWindow) -> Data {
		let host = window.host
		return pixels(at: host.isFlipped ? rect : CGRect(x: rect.minX, y: host.bounds.height - rect.maxY, width: rect.width, height: rect.height), in: window)
	}

	private func pixels(at area: CGRect, in window: TakeoverWindow) -> Data {
		let host = window.host
		guard let bitmap = host.bitmapImageRepForCachingDisplay(in: area) else { return Data() }
		host.cacheDisplay(in: area, to: bitmap)
		return bitmap.bitmapData.map { Data(bytes: $0, count: bitmap.bytesPerRow * bitmap.pixelsHigh) } ?? Data()
	}
}
