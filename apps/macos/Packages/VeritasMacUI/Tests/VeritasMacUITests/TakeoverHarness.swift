import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A window that hosts a view inside a real `TakeoverHost` and takes keys and
/// clicks the way AppKit delivers them: key equivalents first, then the first
/// responder; clicks through `sendEvent` at a point in the window. It is
/// invisible and ignores the real pointer, so it can run beside UI tests.
@MainActor
final class TakeoverWindow {
	let center = TakeoverCenter()
	let window: NSWindow
	let host: NSView
	private weak var focused: NSTextField?

	init(size: CGSize = CGSize(width: 1000, height: 700), @ViewBuilder content: () -> some View) {
		let view = TakeoverHost(center: center) {
			content()
				.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.frame(width: size.width, height: size.height)
		let host = NSHostingView(rootView: view)
		host.frame = CGRect(origin: .zero, size: size)
		window = KeyWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		window.contentView = host
		self.host = host
		window.orderFrontRegardless()
		host.layoutSubtreeIfNeeded()
	}

	func close() {
		window.orderOut(nil)
		window.contentView = nil
		window.close()
	}

	/// Lets SwiftUI run its updates and transactions.
	func settle(_ seconds: Double = 0.15) async {
		let end = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
		while ContinuousClock.now < end {
			host.layoutSubtreeIfNeeded()
			try? await Task.sleep(for: .milliseconds(10))
		}
	}

	/// Waits for `condition`. The default is long because a loaded CI runner queues main-actor work for minutes;
	/// a check that something stays false passes its own short timeout. A true `condition` is never run again, so it can be the press itself.
	func until(_ timeout: Double = 60, _ condition: () -> Bool) async -> Bool {
		let end = ContinuousClock.now + .milliseconds(Int(timeout * 1000))
		while !condition() {
			guard ContinuousClock.now < end else { return false }
			host.layoutSubtreeIfNeeded()
			try? await Task.sleep(for: .milliseconds(10))
		}
		return true
	}

	enum Key {
		case escape, `return`, space, down, right, up, left, pageDown, home, end, tab, backtab

		var characters: String {
			switch self {
			case .escape: "\u{1b}"
			case .return: "\r"
			case .space: " "
			case .down: "\u{F701}"
			case .right: "\u{F703}"
			case .up: "\u{F700}"
			case .left: "\u{F702}"
			case .pageDown: "\u{F72D}"
			case .home: "\u{F729}"
			case .end: "\u{F72B}"
			case .tab: "\t"
			case .backtab: "\u{19}"
			}
		}

		var code: UInt16 {
			switch self {
			case .escape: 53
			case .return: 36
			case .space: 49
			case .down: 125
			case .right: 124
			case .up: 126
			case .left: 123
			case .pageDown: 121
			case .home: 115
			case .end: 119
			case .tab, .backtab: 48
			}
		}
	}

	/// Clicks at a point measured from the window's top left. `count` is 2 for a double-click's second click.
	/// The app only sets `NSApp.currentEvent` for events from its own queue, so this sets it as the queue would.
	func click(_ point: CGPoint, count: Int = 1) {
		mouse([.leftMouseDown, .leftMouseUp], at: point, count: count)
	}

	/// One half of a click, for what happens while the button is held.
	func mouse(_ types: [NSEvent.EventType], at point: CGPoint, count: Int = 1) {
		defer { NSApp.setValue(nil, forKey: "currentEvent") }
		for type in types {
			let finishes = finishesTracking(at: point)
			defer { finishes() }
			let event = NSEvent.mouseEvent(
				with: type, location: CGPoint(x: point.x, y: host.bounds.height - point.y), modifierFlags: [],
				timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
				context: nil, eventNumber: 0, clickCount: count, pressure: 1
			)!
			NSApp.setValue(event, forKey: "currentEvent")
			window.sendEvent(event)
		}
	}

	/// AppKit's own controls and menus wait in a loop for the mouse to come up, and a click a test sends never does, so the
	/// whole run would stop there. Until the returned closure is called, a wait like that ends after two seconds.
	func finishesTracking(at point: CGPoint) -> () -> Void {
		nonisolated(unsafe) var menu: NSMenu?
		nonisolated(unsafe) let up = NSEvent.mouseEvent(
			with: .leftMouseUp, location: CGPoint(x: point.x, y: host.bounds.height - point.y), modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
			context: nil, eventNumber: 0, clickCount: 1, pressure: 0
		)
		let watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { menu = $0.object as? NSMenu }
		let limit = Timer(timeInterval: 2, repeats: true) { _ in
			MainActor.assumeIsolated {
				menu?.cancelTracking()
				up.map { NSApp.postEvent($0, atStart: true) }
			}
		}
		for mode in [RunLoop.Mode.common, .eventTracking] { RunLoop.main.add(limit, forMode: mode) }
		return {
			limit.invalidate()
			NotificationCenter.default.removeObserver(watch)
		}
	}

	/// Shows a click to what watches for clicks and drops it there. On a text or date field AppKit waits for the mouse to come
	/// up, and the test process quits, as if it had passed, when that wait ends.
	func showClick(_ point: CGPoint) {
		(window as? KeyWindow)?.dropsClicks = true
		defer { (window as? KeyWindow)?.dropsClicks = false }
		NSApp.sendEvent(NSEvent.mouseEvent(
			with: .leftMouseDown, location: CGPoint(x: point.x, y: host.bounds.height - point.y), modifierFlags: [],
			timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
			context: nil, eventNumber: 0, clickCount: 1, pressure: 1
		)!)
	}

	/// The middle of an element, from the window's top left.
	func middle(of identifier: String) async throws -> CGPoint {
		let element = try #require(try await ConfirmButtonPressTests.find(identifier, in: self) as? any NSAccessibilityElementProtocol)
		let frame = window.convertFromScreen(element.accessibilityFrame())
		return CGPoint(x: frame.midX, y: host.bounds.height - frame.midY)
	}

	/// Presses a key. Return and Esc wait until a button on screen takes them: on a busy runner a dialog
	/// is up well before its default button is drawn or enabled, and a key pressed then is lost.
	func press(_ key: Key) async {
		switch key {
		case .return, .escape:
			let taken = await until { window.performKeyEquivalent(with: event(.keyDown, key)) }
			if taken {
				window.sendEvent(event(.keyUp, key))
				await settle()
			} else {
				await pressNow(key)
			}
		case .space, .down, .right, .up, .left, .pageDown, .home, .end, .tab, .backtab: await pressNow(key)
		}
	}

	/// Presses a key as NSApplication would, whatever is there to take it: as a key equivalent, then to the first responder.
	func pressNow(_ key: Key) async {
		let down = event(.keyDown, key)
		if !window.performKeyEquivalent(with: down) { window.sendEvent(down) }
		window.sendEvent(event(.keyUp, key))
		await settle()
	}

	/// Presses a key on whatever holds the keys, with no key equivalent tried first, so a view that swallows it is caught.
	func pressHeld(_ key: Key) async {
		window.sendEvent(event(.keyDown, key))
		window.sendEvent(event(.keyUp, key))
		await settle()
	}

	/// Presses a key in the field being typed in, as the app's own queue sends it: straight to the window, as its current event.
	func pressInField(_ key: Key, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) async {
		let down = event(.keyDown, key, at: time)
		NSApp.setValue(down, forKey: "currentEvent")
		window.sendEvent(down)
		NSApp.setValue(nil, forKey: "currentEvent")
		window.sendEvent(event(.keyUp, key, at: time))
		await settle()
	}

	/// Types one character on whatever has the keys, for a control that isn't a text field. The app has no window with the keys
	/// in a test, so it only shows the event to what watches for keys, and the window gets it after.
	func typeKey(_ character: String, code: UInt16 = 0) {
		for type in [NSEvent.EventType.keyDown, .keyUp] {
			let event = NSEvent.keyEvent(
				with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
				context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code
			)!
			if NSApp.keyWindow == nil { NSApp.sendEvent(event) }
			window.sendEvent(event)
		}
	}

	/// One key down, there and then, as the app's own queue would send it. `isRepeat` is for a key still held.
	@discardableResult
	func keyDown(_ key: Key, isRepeat: Bool = false, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
		let down = event(.keyDown, key, isRepeat: isRepeat, at: time)
		NSApp.setValue(down, forKey: "currentEvent")
		defer { NSApp.setValue(nil, forKey: "currentEvent") }
		return window.performKeyEquivalent(with: down)
	}

	private func event(_ type: NSEvent.EventType, _ key: Key, isRepeat: Bool = false, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NSEvent {
		NSEvent.keyEvent(
			with: type, location: .zero, modifierFlags: key == .backtab ? .shift : [], timestamp: time,
			windowNumber: window.windowNumber, context: nil, characters: key.characters,
			charactersIgnoringModifiers: key.characters, isARepeat: isRepeat, keyCode: key.code
		)!
	}

	/// Types into whatever text view is editing, as the field editor receives keys.
	func type(_ text: String) async throws {
		takeEditorBack()
		try #require(await until { self.window.firstResponder is NSTextView }, "a text field is focused: \(String(describing: window.firstResponder))")
		let editor = try #require(window.firstResponder as? NSTextView)
		editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
		focused = nil
		await settle()
	}

	/// SwiftUI has one text editor for the whole process, so a field focused in another test's window takes it,
	/// and this window is left as its own first responder. Only the field this test focused gets it back.
	private func takeEditorBack() {
		guard window.firstResponder === window, let focused, focused.window === window else { return }
		window.makeFirstResponder(focused)
	}

	private func focus(_ field: NSTextField) -> Bool {
		focused = field
		return window.makeFirstResponder(field)
	}

	/// Focuses the text field whose placeholder or current text is `label`.
	func focusField(_ label: String) async throws {
		let field = try #require(Self.textField(in: host) { $0.placeholderString == label || $0.stringValue == label }, "a field \(label)")
		#expect(focus(field))
		await settle()
	}

	/// Waits for the dialog's first field to take focus. Under a loaded parallel run the
	/// dialog's own focus can arrive late, so after a while this clicks into that field instead.
	func waitForTextFocus() async throws {
		let isEditing = { (self.window.firstResponder as? NSTextView)?.superview != nil }
		if !(await until(5, isEditing)) {
			let field = try #require(Self.textField(in: host) { _ in true }, "an editable field")
			window.makeFirstResponder(field)
		}
		try #require(await until(60, isEditing), "a field took focus: \(String(describing: window.firstResponder))")
	}

	/// Clicks into the first amount field, as a person does after typing the payee.
	func focusAmountField() async throws {
		let field = try #require(Self.views(in: host, of: FocusingTextField.self).first, "an amount field")
		#expect(focus(field))
		await settle()
	}

	/// Replaces everything in the focused field.
	func selectAllAndType(_ text: String) async throws {
		takeEditorBack()
		let editor = try #require(window.firstResponder as? NSTextView)
		editor.selectAll(nil)
		try await type(text)
	}

	/// Focuses the first text field that isn't an amount field, such as a name or a rule's text.
	/// Under a loaded run the dialog can drop that focus, so it is given again until it holds.
	func focusFirstPlainField() async throws {
		let field = try #require(Self.textField(in: host) { !($0 is FocusingTextField) }, "a plain text field")
		let isEditing = { (self.window.firstResponder as? NSTextView)?.delegate === field }
		let held = await until {
			if !isEditing() { _ = self.focus(field) }
			return isEditing()
		}
		try #require(held, "the field took focus: \(String(describing: window.firstResponder))")
		await settle()
	}

	func scrollViews() -> [NSScrollView] {
		Self.views(in: host, of: NSScrollView.self)
	}

	static func views<T: NSView>(in view: NSView, of type: T.Type) -> [T] {
		var found: [T] = []
		if let match = view as? T { found.append(match) }
		for subview in view.subviews { found += views(in: subview, of: type) }
		return found
	}

	static func textField(in view: NSView, where match: (NSTextField) -> Bool) -> NSTextField? {
		if let field = view as? NSTextField, field.isEditable, match(field) { return field }
		for subview in view.subviews {
			if let found = textField(in: subview, where: match) { return found }
		}
		return nil
	}
}

/// Counts as the key window without activating the test process, so a click is
/// handled as a click rather than as the one that brings the window forward.
/// It never takes key or main from AppKit: on CI, where windows really become key,
/// parallel suites passed key between their windows, and a field a test had just
/// focused lost its focus to the window.
final class KeyWindow: NSWindow {
	var dropsClicks = false
	private(set) var unhandledKeys = 0
	override func noResponder(for eventSelector: Selector) {
		if eventSelector == #selector(keyDown(with:)) { unhandledKeys += 1 } else { super.noResponder(for: eventSelector) }
	}
	override func sendEvent(_ event: NSEvent) { if !dropsClicks || event.type != .leftMouseDown { super.sendEvent(event) } }
	override var isKeyWindow: Bool { true }
	override var canBecomeKey: Bool { false }
	override var canBecomeMain: Bool { false }
}

/// A dialog that opens as soon as the window shows, and stays closed once closed.
struct PresentedOnce<Content: View>: View {
	let size: TakeoverSize
	@ViewBuilder let content: () -> Content
	@State private var isPresented = true

	var body: some View {
		Color.clear.takeover(isPresented: $isPresented, size: size, content: content)
	}
}

/// A workspace on a fresh import of fixtures/synthetic/all-features, closed and deleted afterwards.
@MainActor
func withAllFeaturesBudget(_ body: (WorkspaceModel) async throws -> Void) async throws {
	let budgets = URL.temporaryDirectory.appending(path: "veritas-takeover-\(UUID().uuidString)", directoryHint: .isDirectory)
	defer { try? FileManager.default.removeItem(at: budgets) }
	let (library, panels) = RealBudgets.library(in: budgets)
	let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels)
	await workspace.importActualZip(RealBudgets.fixture("all-features"))
	do {
		try #require(workspace.phase == .open)
		try await body(workspace)
	} catch {
		await workspace.closeBudget()
		throw error
	}
	await workspace.closeBudget()
}
