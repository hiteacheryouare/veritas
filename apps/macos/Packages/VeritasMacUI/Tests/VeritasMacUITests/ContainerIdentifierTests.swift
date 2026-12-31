import AppKit
import SwiftUI
import Testing
@testable import VeritasMacUI

/// A named container stays its own element around whatever it holds, keeps a lone named child's
/// own name and press, and adds nothing VoiceOver would stop on.
@MainActor
@Suite(.serialized, .processGlobals)
struct ContainerIdentifierTests {
	@Observable final class Pressed {
		var count = 0
	}

	private struct Containers: View {
		let pressed: Pressed

		var body: some View {
			VStack {
				VStack { Text("Alone") }.containerIdentifier("one.text")
				VStack {
					VStack { Text("Inner"); Text("Also inner") }.containerIdentifier("inner")
				}
				.containerIdentifier("one.container")
				VStack { Button("Go") { pressed.count += 1 }.accessibilityIdentifier("go") }.containerIdentifier("one.button")
				VStack { Text("First"); Text("Second") }.containerIdentifier("several")
				Color.clear.frame(width: 10, height: 10).containerIdentifier("none")
				VStack { Text("Heading") }
					.containerIdentifier("labelled")
					.accessibilityLabel("Named")
					.accessibilityAddTraits(.isHeader)
				VStack { Text("Heading") }
					.accessibilityElement(children: .contain)
					.accessibilityIdentifier("handWritten")
					.accessibilityLabel("Named")
					.accessibilityAddTraits(.isHeader)
			}
		}
	}

	private static func value(_ selector: String, of node: NSObject) -> String? {
		let method = NSSelectorFromString(selector)
		guard node.responds(to: method) else { return nil }
		return node.perform(method)?.takeUnretainedValue() as? String
	}

	private static func children(_ node: NSObject) -> [NSObject] {
		ConfirmButtonPressTests.attribute("AXChildren", of: node) as? [NSObject] ?? []
	}

	@Test func aNamedContainerKeepsWhatItHolds() async throws {
		let pressed = Pressed()
		let window = TakeoverWindow(size: CGSize(width: 400, height: 500)) { Containers(pressed: pressed) }
		defer { window.close() }
		_ = try await ConfirmButtonPressTests.find("handWritten", in: window)
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		func named(_ id: String) throws -> NSObject {
			try #require(ConfirmButtonPressTests.element(id, in: window.host), "\(id) is in the accessibility tree")
		}

		#expect(Self.children(try named("one.text")).count == 1, "a lone text is the only element inside, with nothing hidden beside it")
		let outer = try named("one.container")
		#expect(Self.children(outer).map { Self.value("accessibilityIdentifier", of: $0) } == ["inner"], "a lone named container keeps its own name")
		#expect(Self.children(try named("inner")).count == 2)

		let button = try named("go")
		#expect(Self.value("accessibilityRole", of: button) == NSAccessibility.Role.button.rawValue)
		_ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
		#expect(await window.until(5) { pressed.count == 1 }, "a lone button still takes VoiceOver's press")

		#expect(Self.children(try named("several")).count == 2)
		#expect(Self.children(try named("none")).isEmpty)

		let labelled = try named("labelled")
		let handWritten = try named("handWritten")
		for attribute in ["accessibilityLabel", "accessibilityRole", "accessibilitySubrole", "accessibilityRoleDescription"] {
			#expect(Self.value(attribute, of: labelled) == Self.value(attribute, of: handWritten), "\(attribute) is what a hand-written container has")
		}
		#expect(Self.value("accessibilityLabel", of: labelled) == "Named")
		#expect(Self.children(labelled).count == Self.children(handWritten).count)
	}
}
