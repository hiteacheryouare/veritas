import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// VoiceOver reads an envelope row by its name and figures, and hears which row is selected.
@MainActor
@Suite(.serialized, .processGlobals)
struct EnvelopeRowAccessibilityTests {
	@Test func aRowIsReadByNameAndSaysWhenItIsSelected() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-11-15")) {
			let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
			await workspace.reopen(document: StubLaunch.budgetDocument)
			workspace.chooseMonthCount(1)
			let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
			await screen.load()
			let window = TakeoverWindow(size: CGSize(width: 1200, height: 900)) { BudgetScreen(workspace: workspace, screen: screen) }
			defer { window.close() }

			let dining = try await ConfirmButtonPressTests.find("envelope.dining", in: window)
			let label = try #require(Self.label(of: dining), "the row has a spoken label")
			#expect(label.hasPrefix("Dining"), "the label starts with the envelope's name: \(label)")
			#expect(!Self.isSelected(dining))

			screen.selection = "dining"
			await window.settle(0.5)
			let selected = try await ConfirmButtonPressTests.find("envelope.dining", in: window)
			#expect(Self.isSelected(selected), "the selected row says so")
			#expect(!Self.isSelected(try await ConfirmButtonPressTests.find("envelope.groceries", in: window)))
		}
	}

	private static func label(of element: NSObject) -> String? {
		let selector = NSSelectorFromString("accessibilityLabel")
		guard element.responds(to: selector) else { return nil }
		return (element.perform(selector)?.takeUnretainedValue() as? String).flatMap { $0.isEmpty ? nil : $0 }
	}

	private static func isSelected(_ element: NSObject) -> Bool {
		let selector = NSSelectorFromString("isAccessibilitySelected")
		guard element.responds(to: selector) else { return false }
		typealias Getter = @convention(c) (NSObject, Selector) -> Bool
		return unsafeBitCast(element.method(for: selector), to: Getter.self)(element, selector)
	}
}
