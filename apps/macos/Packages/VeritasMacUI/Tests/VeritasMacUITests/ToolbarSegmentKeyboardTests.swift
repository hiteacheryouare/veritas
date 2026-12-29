import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A toolbar's segmented choice is one keyboard stop, as the system's is: the
/// left and right arrows move the selection while it has focus, and Tab moves
/// on to the next control. Like the system's, it takes focus only when the
/// Mac's keyboard navigation setting is on, and a test can't turn that on.
@MainActor
@Suite(.serialized)
struct ToolbarSegmentKeyboardTests {
	@Observable final class Chosen {
		var page = "bills"
		var movesElsewhere = 0
		var focusElsewhere = false
	}

	/// The segments, then another control that takes keyboard focus and counts the arrows it gets.
	/// It isn't a text field: a field editor in a test process can crash it through ViewBridge.
	private struct Controls: View {
		@Bindable var chosen: Chosen
		@FocusState private var elsewhereFocused: Bool

		var body: some View {
			VStack {
				ToolbarSegments("Pages", selection: $chosen.page, options: [("bills", "Bills"), ("rules", "Rules"), ("payees", "Payees")])
				Text("Elsewhere")
					.focusable()
					.focused($elsewhereFocused)
					.onMoveCommand { _ in chosen.movesElsewhere += 1 }
			}
			.padding(Spacing.s4)
			.frame(width: 400, height: 200)
			.onChange(of: chosen.focusElsewhere) { _, focus in elsewhereFocused = focus }
		}
	}

	@MainActor
	private final class Window {
		let window: NSWindow
		let host: NSView

		init(_ chosen: Chosen) {
			let host = NSHostingView(rootView: Controls(chosen: chosen))
			host.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
			window = KeyWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			window.animationBehavior = .none
			window.alphaValue = 0
			window.ignoresMouseEvents = true
			window.contentView = host
			self.host = host
			window.orderFrontRegardless()
			window.makeKey()
			window.makeFirstResponder(host)
		}

		func settle() async {
			for _ in 0..<10 {
				host.layoutSubtreeIfNeeded()
				try? await Task.sleep(for: .milliseconds(15))
			}
		}

		func tab() async {
			window.selectNextKeyView(nil)
			await settle()
		}

		func arrow(_ direction: MoveCommandDirection) async {
			let (code, key) = direction == .left ? (UInt16(123), NSLeftArrowFunctionKey) : (124, NSRightArrowFunctionKey)
			let characters = String(UnicodeScalar(UInt16(key))!)
			for type in [NSEvent.EventType.keyDown, .keyUp] {
				let event = NSEvent.keyEvent(
					with: type, location: .zero, modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime,
					windowNumber: window.windowNumber, context: nil, characters: characters,
					charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
				)!
				window.sendEvent(event)
			}
			await settle()
		}

	}

	@Test func theArrowsStepToTheNeighbouringSegmentAndStopAtTheEnds() {
		let pages = ["bills", "rules", "payees"]
		let step = { (page: String, direction: MoveCommandDirection) in
			ToolbarSegments<String>.value(after: page, moving: direction, in: pages)
		}
		#expect(step("bills", .right) == "rules")
		#expect(step("rules", .right) == "payees")
		#expect(step("rules", .left) == "bills")
		#expect(step("payees", .right) == nil, "the last segment holds, it doesn't wrap")
		#expect(step("bills", .left) == nil, "the first segment holds, it doesn't wrap")
		#expect(step("bills", .up) == nil && step("bills", .down) == nil, "up and down belong to whatever is around it")
	}

	@Test func whileAnotherControlHasFocusTheArrowsLeaveTheChoiceAlone() async throws {
		let chosen = Chosen()
		let window = Window(chosen)
		defer { window.window.close() }
		await window.settle()
		chosen.focusElsewhere = true
		await window.settle()

		await window.arrow(.right)
		await window.arrow(.right)
		await window.arrow(.left)
		#expect(chosen.movesElsewhere == 3, "the other control has focus and takes the arrows")
		#expect(chosen.page == "bills")
	}

	@Test(.enabled("the Mac's keyboard navigation setting is off") { await MainActor.run { NSApplication.shared.isFullKeyboardAccessEnabled } })
	func withFocusTheArrowsMoveTheChoiceAndTabMovesOn() async throws {
		let chosen = Chosen()
		let window = Window(chosen)
		defer { window.window.close() }
		await window.settle()

		await window.tab()
		await window.arrow(.right)
		#expect(chosen.page == "rules", "the segments are the first stop")
		await window.arrow(.right)
		await window.arrow(.right)
		#expect(chosen.page == "payees", "the last segment holds")
		await window.arrow(.left)
		#expect(chosen.page == "rules")
		#expect(chosen.movesElsewhere == 0)

		await window.tab()
		await window.arrow(.left)
		#expect(chosen.movesElsewhere == 1, "Tab moves on to the next control, which takes the arrows")
		#expect(chosen.page == "rules")
	}
}
