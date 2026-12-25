import AppKit
import Observation
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The component set in a live window: a field styled with `veritasField()`
/// still takes focus from the caller's own `.focused` binding, and gives it back.
@MainActor
@Suite(.serialized)
struct ComponentBehaviorTests {
	@Observable final class Focus {
		var which: Int?
	}

	private struct TwoFields: View {
		let focus: Focus
		@FocusState private var focused: Int?
		@State private var first = ""
		@State private var second = ""

		var body: some View {
			VStack {
				TextField("First", text: $first).veritasField().focused($focused, equals: 1)
				TextField("Second", text: $second).veritasField().focused($focused, equals: 2)
			}
			.padding(20)
			.frame(width: 240)
			.onChange(of: focus.which) { _, which in focused = which }
			.onChange(of: focused) { _, which in focus.which = which }
		}
	}

	private func host(_ view: some View) -> NSWindow {
		let host = NSHostingView(rootView: view)
		host.frame.size = host.fittingSize
		let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.contentView = host
		window.orderFrontRegardless()
		window.makeKey()
		RunLoop.main.run(until: .now.addingTimeInterval(0.3))
		return window
	}

	private func editedText(_ window: NSWindow) -> NSTextField? {
		guard let editor = window.firstResponder as? NSTextView else { return nil }
		return editor.delegate as? NSTextField
	}

	@Test func theCallersFocusBindingMovesFocusIntoAStyledField() throws {
		let focus = Focus()
		let window = host(TwoFields(focus: focus))
		defer { window.orderOut(nil) }
		focus.which = 2
		RunLoop.main.run(until: .now.addingTimeInterval(0.3))
		let field = try #require(editedText(window), "the second field is editing")
		#expect(field.placeholderString == "Second")
		focus.which = 1
		RunLoop.main.run(until: .now.addingTimeInterval(0.3))
		#expect(editedText(window)?.placeholderString == "First")
	}
}
