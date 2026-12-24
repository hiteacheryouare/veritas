import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// Tab walks a filter in reading order: field, operator, value, then Remove,
/// whether the operator sits beside the field or under it (#263). A test can't
/// turn on the Mac's keyboard navigation setting, which Tab needs to stop on a
/// menu or a button, so this reads the order from the accessibility frames.
@MainActor
@Suite(.serialized, .processGlobals)
struct ConditionsEditorTabOrderTests {
	private struct Stop {
		let name: String
		let frame: CGRect
	}

	/// The report editor's 308pt row puts "is greater than or equals" under the field; 640 keeps it beside.
	@Test(arguments: [(CGFloat(308), true), (640, false)])
	func tabGoesFieldOperatorValueThenRemove(width: CGFloat, stacks: Bool) async throws {
		Self.setEnhancedInterface(true)
		defer { Self.setEnhancedInterface(false) }
		let condition = RuleCondition(field: .date, op: .gte, value: .date(date: "2026-12-23"))
		let editor = VStack(alignment: .leading) {
			ConditionsEditor(conditions: .constant([condition]), matchAny: .constant(false), names: .empty)
		}
		.frame(width: width, alignment: .topLeading)
		let host = NSHostingView(rootView: editor)
		host.frame = CGRect(origin: .zero, size: CGSize(width: width, height: host.fittingSize.height))
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		window.orderFrontRegardless()
		defer { window.close() }
		var stops: [Stop] = []
		for _ in 0..<100 where stops.count < 4 {
			host.layoutSubtreeIfNeeded()
			_ = window.accessibilityHitTest(window.convertPoint(toScreen: CGPoint(x: host.bounds.midX, y: host.bounds.midY)))
			stops = Self.walk(host as NSObject, depth: 0).compactMap(Self.stop)
			try? await Task.sleep(for: .milliseconds(20))
		}
		let names = stops.map(\.name)
		try #require(Set(names) == ["menu", "date", "Remove Filter"] && names.count == 4, "\(names)")
		let menus = stops.filter { $0.name == "menu" }
		#expect((menus[1].frame.minY < menus[0].frame.minY) == stacks, "the operator is \(stacks ? "under" : "beside") the field")
		let readingOrder = stops.sorted { a, b in
			abs(a.frame.midY - b.frame.midY) > 4 ? a.frame.midY > b.frame.midY : a.frame.minX < b.frame.minX
		}
		#expect(readingOrder.map(\.name) == ["menu", "menu", "date", "Remove Filter"], "\(readingOrder.map { "\($0.name) \($0.frame)" })")
		#expect(readingOrder.first?.frame == menus[0].frame, "the field comes first")
		let remove = try #require(stops.last { $0.name == "Remove Filter" })
		#expect(abs(remove.frame.maxX - width) < 1, "Remove keeps to the row's trailing edge, at \(remove.frame.maxX) of \(width)")
	}

	private static func stop(_ element: NSObject) -> Stop? {
		guard let frame = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue, frame.width > 0 else { return nil }
		switch text(element, "accessibilityRole") {
		case NSAccessibility.Role.popUpButton.rawValue: return Stop(name: "menu", frame: frame)
		case NSAccessibility.Role.button.rawValue where text(element, "accessibilityLabel") == "Remove Filter": return Stop(name: "Remove Filter", frame: frame)
		case _ where element is NSDatePickerCell: return Stop(name: "date", frame: frame)
		default: return nil
		}
	}

	private static func text(_ element: NSObject, _ selector: String) -> String? {
		let method = NSSelectorFromString(selector)
		guard element.responds(to: method) else { return nil }
		return element.perform(method)?.takeUnretainedValue() as? String
	}

	private static func walk(_ element: NSObject, depth: Int) -> [NSObject] {
		guard depth < 16 else { return [] }
		let methodForm = (element as? NSAccessibilityProtocol)?.accessibilityChildren() as? [NSObject] ?? []
		let children = methodForm.isEmpty
			? element.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: "AXChildren")?.takeUnretainedValue() as? [NSObject] ?? []
			: methodForm
		return [element] + children.flatMap { walk($0, depth: depth + 1) }
	}

	private static func setEnhancedInterface(_ on: Bool) {
		NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface")
	}
}
