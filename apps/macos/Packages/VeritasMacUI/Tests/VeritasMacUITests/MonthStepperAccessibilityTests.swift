import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The toolbar's month arrows say which way they go, with one month on the page
/// and with several, before and after a step away from this month brings Today in.
@MainActor
@Suite(.serialized, .processGlobals)
struct MonthStepperAccessibilityTests {
	@Test(arguments: [(927.0, 1), (1700.0, 4)])
	func eachArrowIsLabelledForItsOwnDirection(width: Double, months: Int) async throws {
		let probe = try await WorkspaceProbe(width: width)
		defer { probe.close() }
		let reader = ToolbarAccessibility(window: probe.window)
		defer { reader.close() }
		try await probe.settle()
		await reader.until { Self.isLabelled(reader) }
		#expect(probe.workspace.fittingMonthCount == months)
		expectArrows(reader.labels(), "\(months) months")
		expectHelp(reader.helps(), "\(months) months")

		reader.press("budget.previousMonth")
		try await probe.settle()
		await reader.until { Self.isLabelled(reader) && (months > 1 || reader.labels()["budget.today"] != nil) }
		expectArrows(reader.labels(), "\(months) months, a month back")
		expectHelp(reader.helps(), "\(months) months, a month back")
	}

	/// SwiftUI can add a control to the tree before its words, so a busy runner reads empty ones for a while.
	private static func isLabelled(_ reader: ToolbarAccessibility) -> Bool {
		let (labels, helps) = (reader.labels(), reader.helps())
		return labels.filter { $0.key != "budget.today" } == arrows && labels["budget.today"] ?? today == today
			&& arrows.keys.allSatisfy { helps[$0] == Self.helps[$0] } && helps["budget.today"] ?? todayHelp == todayHelp
	}

	/// Today comes and goes with the range; while it shows, it says where it goes.
	private func expectArrows(_ labels: [String: String], _ state: String) {
		#expect(labels.filter { $0.key != "budget.today" } == Self.arrows, "\(state): \(labels)")
		if let today = labels["budget.today"] {
			#expect(today == Self.today, "\(state)")
		}
	}

	/// Each button's tooltip is its own, so VoiceOver never reads one control's help on another.
	private func expectHelp(_ helps: [String: String], _ state: String) {
		for arrow in Self.arrows.keys { #expect(helps[arrow] == Self.helps[arrow], "\(state): \(helps)") }
		if let today = helps["budget.today"] {
			#expect(today == Self.todayHelp, "\(state)")
		}
	}

	private static let arrows = ["budget.previousMonth": "Previous Month", "budget.nextMonth": "Next Month"]
	private static let helps = ["budget.previousMonth": "Previous Month (⌘←)", "budget.nextMonth": "Next Month (⌘→)"]
	private static let (today, todayHelp) = ("Go to This Month", "Go to this month")
}

/// SwiftUI builds its accessibility nodes only for a client that asks, which a
/// test process has to stand in for.
@MainActor
final class ToolbarAccessibility {
	private let window: NSWindow

	init(window: NSWindow) {
		self.window = window
		Self.setEnhancedInterface(true)
	}

	func close() {
		Self.setEnhancedInterface(false)
	}

	/// A busy CI runner once found none of these nodes after the window held still. This gives up
	/// after a while, so a toolbar without them still fails what reads it next.
	func arrowsAppear() async {
		await until {
			let found = labels()
			return found["budget.previousMonth"] != nil && found["budget.nextMonth"] != nil
		}
	}

	@discardableResult
	func until(_ condition: () -> Bool) async -> Bool {
		guard let host = window.contentView else { return false }
		return await EffectLog.until(host, EffectLog.patience, condition)
	}

	/// Every `budget.*` control in the toolbar but Add Transaction and Move Budget, by identifier.
	func labels() -> [String: String] {
		var found: [String: String] = [:]
		for node in nodes() {
			let id = Self.value(node, "accessibilityIdentifier") as? String ?? ""
			guard id.hasPrefix("budget."), !["budget.addTransaction", "budget.moveBudget", "budget.monthLabel"].contains(id) else { continue }
			found[id] = Self.value(node, "accessibilityLabel") as? String ?? ""
		}
		return found
	}

	/// The same controls' tooltips, as VoiceOver reads them after the label.
	func helps() -> [String: String] {
		var found: [String: String] = [:]
		for node in nodes() {
			let id = Self.value(node, "accessibilityIdentifier") as? String ?? ""
			guard id.hasPrefix("budget."), !["budget.addTransaction", "budget.moveBudget", "budget.monthLabel"].contains(id) else { continue }
			found[id] = Self.value(node, "accessibilityHelp") as? String ?? ""
		}
		return found
	}

	func press(_ id: String) {
		let node = nodes().first { (Self.value($0, "accessibilityIdentifier") as? String) == id }
		_ = node?.perform(NSSelectorFromString("accessibilityPerformPress"))
	}

	private func nodes() -> [NSObject] {
		let toolbar = (Self.attribute(window, "AXChildren") as? [NSObject])?.first { (Self.attribute($0, "AXRole") as? String) == "AXToolbar" }
		return toolbar.map { walk($0, depth: 0) } ?? []
	}

	private func walk(_ element: NSObject, depth: Int) -> [NSObject] {
		guard depth < 12 else { return [] }
		let children = (Self.isSwiftUINode(element) ? Self.value(element, "accessibilityChildren") : Self.attribute(element, "AXChildren")) as? [NSObject] ?? []
		return [element] + children.flatMap { walk($0, depth: depth + 1) }
	}

	private static func isSwiftUINode(_ element: NSObject) -> Bool {
		String(describing: type(of: element)).contains("AccessibilityNode")
	}

	private static func value(_ element: NSObject, _ selector: String) -> Any? {
		guard element.responds(to: NSSelectorFromString(selector)) else { return attribute(element, selector) }
		return element.perform(NSSelectorFromString(selector))?.takeUnretainedValue()
	}

	private static func attribute(_ element: NSObject, _ name: String) -> Any? {
		element.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: name)?.takeUnretainedValue()
	}

	private static func setEnhancedInterface(_ on: Bool) {
		NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface")
	}
}
