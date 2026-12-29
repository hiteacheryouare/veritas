import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A confirm's action pressed the way VoiceOver presses it. AppKit's
/// accessibility press runs the button's own action and skips its style, so a
/// confirm that relied on the style to close stayed open.
@MainActor
@Suite(.serialized, .processGlobals)
struct ConfirmButtonPressTests {
	@Observable final class Ran {
		var count = 0
	}

	private struct Asking<Action: View>: View {
		@State private var isPresented = true
		@ViewBuilder let action: () -> Action

		var body: some View {
			Color.clear.takeoverConfirm("Delete this?", isPresented: $isPresented, message: "It goes for good.", actions: action)
		}
	}

	/// Asked the way the accessibility server asks. SwiftUI's nodes answer the
	/// method form; the hosting view answers the attribute form.
	static func attribute(_ name: String, of object: Any) -> Any? {
		guard let object = object as? NSObject else { return nil }
		let method = NSSelectorFromString(["AXChildren": "accessibilityChildren", "AXRole": "accessibilityRole", "AXTitle": "accessibilityLabel"][name] ?? "accessibilityIdentifier")
		if object.responds(to: method), let value = object.perform(method)?.takeUnretainedValue(), (value as? [Any])?.isEmpty != true {
			return value
		}
		return object.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: name)?.takeUnretainedValue()
	}

	static func element(_ identifier: String, in root: Any) -> NSObject? {
		if attribute("AXIdentifier", of: root) as? String == identifier { return root as? NSObject }
		for child in attribute("AXChildren", of: root) as? [Any] ?? [] {
			if let found = element(identifier, in: child) { return found }
		}
		return nil
	}

	/// An element of a popover open over `window`. Its nodes too are only built for an assistive app.
	static func inPopover(_ identifier: String, of window: TakeoverWindow) -> NSObject? {
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		return popovers(of: window).lazy.compactMap { popover in
			_ = popover.accessibilityHitTest(CGPoint(x: popover.frame.midX, y: popover.frame.midY))
			return popover.contentView.flatMap { element(identifier, in: $0) }
		}.first
	}

	static func popovers(of window: TakeoverWindow) -> [NSWindow] {
		NSApp.windows.filter { $0.isVisible && $0.parent === window.window }
	}

	/// Every value and label VoiceOver would read under `root`.
	static func spoken(in root: Any) -> [String] {
		let own = ["accessibilityValue", "accessibilityLabel"].compactMap { name -> String? in
			let object = root as? NSObject
			let selector = NSSelectorFromString(name)
			guard object?.responds(to: selector) == true else { return nil }
			return object?.perform(selector)?.takeUnretainedValue() as? String
		}
		return own + (attribute("AXChildren", of: root) as? [Any] ?? []).flatMap(spoken)
	}

	/// Presses the element as VoiceOver does. SwiftUI builds its accessibility
	/// nodes only for an assistive app, which announces itself with this attribute.
	static func press(_ identifier: String, times: Int = 1, in window: TakeoverWindow) async throws {
		let button = try await enabled(identifier, in: window)
		let press = NSSelectorFromString("accessibilityPerformPress")
		try #require(button.responds(to: press))
		for _ in 0..<times { _ = button.perform(press) }
	}

	/// The element once it takes a press. A dialog can show its button well before it has what it needs to enable it.
	static func enabled(_ identifier: String, in window: TakeoverWindow) async throws -> NSObject {
		var button = try await find(identifier, in: window)
		_ = await window.until {
			button = element(identifier, in: window.host) ?? button
			return isEnabled(button)
		}
		return button
	}

	static func isEnabled(_ element: NSObject) -> Bool {
		let selector = NSSelectorFromString("isAccessibilityEnabled")
		guard element.responds(to: selector) else { return true }
		typealias Getter = @convention(c) (NSObject, Selector) -> Bool
		return unsafeBitCast(element.method(for: selector), to: Getter.self)(element, selector)
	}

	static func find(_ identifier: String, in window: TakeoverWindow) async throws -> NSObject {
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		var found: NSObject?
		_ = await window.until {
			_ = window.window.accessibilityHitTest(window.window.convertPoint(toScreen: CGPoint(x: window.host.bounds.midX, y: window.host.bounds.midY)))
			found = element(identifier, in: window.host)
			return found != nil
		}
		return try #require(found, "\(identifier) is in the accessibility tree")
	}

	@Test func aPlainButtonPressedByAccessibilityRunsButLeavesTheConfirmOpen() async throws {
		let ran = Ran()
		let window = TakeoverWindow {
			Asking {
				Button("Delete", role: .destructive) { ran.count += 1 }
					.accessibilityIdentifier("confirm.delete")
			}
		}
		defer { window.close() }
		#expect(await window.until { window.center.entries.count == 1 }, "the confirm opened")

		try await Self.press("confirm.delete", in: window)

		#expect(await window.until { ran.count == 1 }, "the action ran")
		#expect(!(await window.until(1) { window.center.entries.isEmpty }), "this is the bug ConfirmButton fixes")
	}

	@Test func aConfirmButtonPressedByAccessibilityRunsAndClosesTheConfirm() async throws {
		let ran = Ran()
		let window = TakeoverWindow {
			Asking {
				ConfirmButton("Delete", role: .destructive) { ran.count += 1 }
					.accessibilityIdentifier("confirm.delete")
			}
		}
		defer { window.close() }
		#expect(await window.until { window.center.entries.count == 1 }, "the confirm opened")

		try await Self.press("confirm.delete", in: window)

		#expect(await window.until { window.center.entries.isEmpty }, "the confirm closed")
		#expect(ran.count == 1, "the action ran once")
	}

	@Test func aConfirmButtonClickedRunsOnceAndClosesTheConfirm() async throws {
		let ran = Ran()
		let window = TakeoverWindow {
			Asking {
				ConfirmButton("Delete", role: .destructive) { ran.count += 1 }
			}
		}
		defer { window.close() }
		#expect(await window.until { window.center.entries.count == 1 }, "the confirm opened")

		await window.press(.return)

		#expect(await window.until { window.center.entries.isEmpty }, "the confirm closed")
		#expect(ran.count == 1, "the style's close didn't run the action again")
	}

	@Test func aSecondReturnBeforeTheConfirmClosesRunsNothing() async throws {
		let ran = Ran()
		let window = TakeoverWindow {
			Asking {
				ConfirmButton("Delete", role: .destructive) { ran.count += 1 }
					.accessibilityIdentifier("confirm.delete")
			}
		}
		defer { window.close() }
		#expect(await window.until { window.center.entries.count == 1 }, "the confirm opened")

		try await Self.press("confirm.delete", times: 3, in: window)

		#expect(await window.until { window.center.entries.isEmpty }, "the confirm closed")
		#expect(ran.count == 1)
	}

	@Test func theErrorAlertsCloseClosesItWhenPressedByAccessibility() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let window = TakeoverWindow { Color.clear.errorAlert(model: workspace) }
		defer { window.close() }
		workspace.alert = ErrorAlert(title: "We couldn't save the budget.")
		#expect(await window.until { window.center.entries.count == 1 }, "the alert opened")

		try await Self.press("errorAlert.close", in: window)

		#expect(await window.until { window.center.entries.isEmpty }, "the alert closed")
		#expect(workspace.alert == nil)
	}
}
