import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// The amount field every screen uses (R-BUD-3). It opens with the value
/// selected, or with the caret after what was typed to open it, shapes each keystroke through the core, and reports Return, Tab
/// and Esc to `exit`. Without one those keys do what they do in the rest of the dialog. It's an NSTextField because it must take focus the moment it
/// appears, which a SwiftUI field inserted mid-update can't.
struct AmountTextField: NSViewRepresentable {
	enum Exit {
		case next
		case previous
		case done
		case cancel
	}

	let field: AmountFieldModel
	var alignment: NSTextAlignment = .right
	/// Off in a form whose first field is something else.
	var takesFocus = true
	/// Wrong for a reason the field can't know, such as rows that come to too much.
	var hasProblem = false
	/// What VoiceOver calls the field. Without one it takes its LabeledRow's title.
	var label: String?
	var exit: ((Exit) -> Void)?
	/// Runs before Return, Tab or Esc does what it does in the rest of the dialog.
	var leaving: (() -> Void)?
	/// What Esc does where no button answers to it.
	var cancel: (() -> Void)?

	func makeNSView(context: Context) -> FocusingTextField {
		let view = FocusingTextField()
		view.takesFocus = takesFocus
		view.stringValue = field.text
		view.opensWithSelection = field.isUntouched
		view.alignment = alignment
		view.font = NSFont.monospacedDigitSystemFont(ofSize: TextSize.body.rawValue, weight: .medium)
			.withDesign(.rounded)
		view.delegate = context.coordinator
		view.focusRingType = .none
		view.setAccessibilityIdentifier("amountField")
		return view
	}

	/// Gives up first responder as it goes, so its field editor isn't left
	/// holding the window's keys.
	static func dismantleNSView(_ view: FocusingTextField, coordinator: Coordinator) {
		if view.currentEditor() != nil { view.window?.makeFirstResponder(nil) }
	}

	func updateNSView(_ view: FocusingTextField, context: Context) {
		context.coordinator.parent = self
		if view.stringValue != field.text {
			view.stringValue = field.text
			if field.isUntouched {
				view.currentEditor()?.selectAll(nil)
			} else {
				view.currentEditor()?.selectedRange = NSRange(location: field.text.utf16.count, length: 0)
			}
		}
		view.setAccessibilityLabel(label ?? context.environment.amountFieldLabel ?? "Amount")
		view.hasProblem = hasProblem || field.problem != nil
		view.increasesContrast = context.environment.colorSchemeContrast == .increased
		view.isLarge = context.environment.controlSize == .large
		view.refreshBorder()
	}

	func makeCoordinator() -> Coordinator {
		Coordinator(parent: self)
	}

	@MainActor
	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: AmountTextField

		init(parent: AmountTextField) {
			self.parent = parent
		}

		func controlTextDidChange(_ notification: Notification) {
			guard let view = notification.object as? NSTextField else { return }
			parent.field.type(view.stringValue)
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
			let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
			let key: Exit
			switch selector {
			case #selector(NSResponder.insertNewline(_:)): key = shift ? .previous : .next
			case #selector(NSResponder.insertTab(_:)): key = .next
			case #selector(NSResponder.insertBacktab(_:)): key = .previous
			case #selector(NSResponder.cancelOperation(_:)): key = .cancel
			default: return false
			}
			if let exit = parent.exit {
				exit(key)
				return true
			}
			parent.leaving?()
			let isTab = selector == #selector(NSResponder.insertTab(_:)) || selector == #selector(NSResponder.insertBacktab(_:))
			guard !isTab else { return false }
			if pressesButton(in: control.window) { return true }
			guard key == .cancel, let cancel = parent.cancel else { return false }
			cancel()
			return true
		}

		/// The dialog's default or cancel button, which answers to the key and not to the field's command.
		private func pressesButton(in window: NSWindow?) -> Bool {
			guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
			return window?.performKeyEquivalent(with: event) == true
		}
	}
}

final class FocusingTextField: NSTextField {
	override static var cellClass: AnyClass? {
		get { AmountFieldCell.self }
		set {}
	}

	override init(frame: NSRect) {
		super.init(frame: frame)
		isEditable = true
		isSelectable = true
		isBezeled = false
		drawsBackground = false
		cell?.isScrollable = true
		cell?.wraps = false
	}

	required init?(coder: NSCoder) { nil }

	/// `.veritasField()`'s heights, so an amount lines up with a text field in the same form.
	var isLarge = false {
		didSet { if isLarge != oldValue { invalidateIntrinsicContentSize() } }
	}

	override var intrinsicContentSize: NSSize {
		NSSize(width: NSView.noIntrinsicMetric, height: isLarge ? Size.control : Size.controlSmall - 2)
	}

	var takesFocus = true
	/// Off when a typed key opened the field, so the next key appends to it.
	var opensWithSelection = true

	var hasProblem = false {
		didSet { refreshBorder() }
	}

	var increasesContrast = false {
		didSet { refreshBorder() }
	}

	private var isFocused = false

	/// The edge `.veritasField()` has at rest. The system's focus ring can't take the accent, so the field draws its own.
	func refreshBorder() {
		let (color, width): (ColorToken, CGFloat) = if hasProblem { (.danger, 1.5) } else if isFocused { (.focusRing, 2) } else { (increasesContrast ? .textTertiary : .edgeControl, 1) }
		layer?.borderWidth = width
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let edge = color.nsColor.cgColor
			layer?.borderColor = isEnabled ? edge : edge.copy(alpha: edge.alpha * 0.55)
			layer?.backgroundColor = ColorToken.surfaceField.nsColor.cgColor
		}
	}

	override var isEnabled: Bool {
		didSet { refreshBorder() }
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		refreshBorder()
	}

	override func becomeFirstResponder() -> Bool {
		let accepted = super.becomeFirstResponder()
		isFocused = accepted
		refreshBorder()
		return accepted
	}

	override func textDidEndEditing(_ notification: Notification) {
		super.textDidEndEditing(notification)
		isFocused = false
		refreshBorder()
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		guard let window else { return }
		wantsLayer = true
		layer?.cornerRadius = Radius.field
		refreshBorder()
		guard takesFocus else { return }
		takeFocus(in: window)
		// A popover's window isn't key yet as the field joins it, so the keys stay behind; a turn later it is.
		Task { @MainActor [weak self] in
			guard let self, self.window === window, window.isVisible, !self.hasKeys else { return }
			if !window.isKeyWindow, window.canBecomeKey { window.makeKey() }
			self.takeFocus(in: window)
		}
	}

	private var hasKeys: Bool {
		guard let window, window.isKeyWindow, let editor = currentEditor() else { return false }
		return window.firstResponder === editor
	}

	private func takeFocus(in window: NSWindow) {
		window.makeFirstResponder(self)
		if opensWithSelection {
			currentEditor()?.selectAll(nil)
		} else {
			currentEditor()?.selectedRange = NSRange(location: stringValue.utf16.count, length: 0)
		}
	}
}

/// Without a bezel, a field's text sits at its top edge. This centers it, with the field's own padding.
private final class AmountFieldCell: NSTextFieldCell {
	private func text(in rect: NSRect) -> NSRect {
		let height = min(cellSize(forBounds: rect).height, rect.height)
		return NSRect(x: rect.minX + Spacing.s1, y: rect.minY + ((rect.height - height) / 2).rounded(), width: max(rect.width - 2 * Spacing.s1, 0), height: height)
	}

	override func drawInterior(withFrame frame: NSRect, in view: NSView) {
		super.drawInterior(withFrame: text(in: frame), in: view)
	}

	override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
		super.edit(withFrame: text(in: rect), in: view, editor: editor, delegate: delegate, event: event)
	}

	override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
		super.select(withFrame: text(in: rect), in: view, editor: editor, delegate: delegate, start: start, length: length)
	}
}

private extension NSFont {
	func withDesign(_ design: NSFontDescriptor.SystemDesign) -> NSFont {
		fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: pointSize) } ?? self
	}
}

extension EnvironmentValues {
	@Entry var amountFieldLabel: String?
}
