import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// A notes field that offers the budget's tags once the word being typed starts
/// with `#`: ↑ and ↓ choose, Return or Tab writes the tag, Esc closes the list.
struct TagNotesField: View {
	@Binding var text: String
	let prompt: String
	let completion: TagCompletionModel
	var alignment: NSTextAlignment = .right
	let identifier: String

	var body: some View {
		TagNotesFieldRepresentable(text: $text, prompt: prompt, completion: completion, alignment: alignment, identifier: identifier, isShowing: completion.isShowing)
	}
}

private struct TagNotesFieldRepresentable: NSViewRepresentable {
	@Binding var text: String
	let prompt: String
	let completion: TagCompletionModel
	let alignment: NSTextAlignment
	let identifier: String
	let isShowing: Bool

	func makeCoordinator() -> Coordinator { Coordinator(self) }

	func makeNSView(context: Context) -> NSTextField {
		let field = NSTextField(string: text)
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.font = .systemFont(ofSize: TextSize.body.rawValue)
		field.placeholderString = prompt
		field.alignment = alignment
		field.cell?.usesSingleLineMode = true
		field.cell?.lineBreakMode = .byTruncatingTail
		field.delegate = context.coordinator
		field.setAccessibilityLabel("Notes")
		field.setAccessibilityIdentifier(identifier)
		field.setContentHuggingPriority(.defaultLow, for: .horizontal)
		context.coordinator.field = field
		return field
	}

	func updateNSView(_ field: NSTextField, context: Context) {
		context.coordinator.parent = self
		if field.currentEditor() == nil, field.stringValue != text { field.stringValue = text }
		context.coordinator.sync(isShowing: isShowing)
	}

	@MainActor
	final class Coordinator: NSObject, NSTextFieldDelegate, NSPopoverDelegate {
		var parent: TagNotesFieldRepresentable
		weak var field: NSTextField?
		private var popover: NSPopover?
		private var selectionObserver: (any NSObjectProtocol)?
		private var lastQuery: (text: String, cursor: UInt32)?
		private var isApplyingEdit = false

		init(_ parent: TagNotesFieldRepresentable) {
			self.parent = parent
		}

		func controlTextDidBeginEditing(_ notification: Notification) {
			guard let editor = field?.currentEditor() else { return }
			selectionObserver = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: editor, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?.refreshSuggestions() }
			}
		}

		func controlTextDidChange(_ notification: Notification) {
			guard let field else { return }
			parent.text = field.stringValue
			refreshSuggestions()
		}

		private func refreshSuggestions() {
			guard !isApplyingEdit, let field, let editor = field.currentEditor() else { return }
			let text = field.stringValue
			let cursor = UInt32(editor.selectedRange.location)
			guard lastQuery?.text != text || lastQuery?.cursor != cursor else { return }
			lastQuery = (text, cursor)
			Task { await parent.completion.update(text: text, cursor: cursor) }
		}

		func controlTextDidEndEditing(_ notification: Notification) {
			selectionObserver.map(NotificationCenter.default.removeObserver)
			selectionObserver = nil
			lastQuery = nil
			Task { @MainActor in
				try? await Task.sleep(for: .milliseconds(200))
				parent.completion.dismiss()
			}
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
			let completion = parent.completion
			guard completion.isShowing else { return false }
			switch selector {
			case #selector(NSResponder.moveUp(_:)): completion.moveHighlight(by: -1)
			case #selector(NSResponder.moveDown(_:)): completion.moveHighlight(by: 1)
			case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): accept(nil)
			case #selector(NSResponder.cancelOperation(_:)): completion.dismiss()
			default: return false
			}
			return true
		}

		func accept(_ index: Int?) {
			guard let field else { return }
			let current = field.stringValue
			Task {
				guard let edit = await parent.completion.accept(index, in: current) else { return }
				field.window?.makeFirstResponder(field)
				isApplyingEdit = true
				field.stringValue = edit.text
				field.currentEditor()?.selectedRange = NSRange(location: Int(edit.cursor), length: 0)
				isApplyingEdit = false
				lastQuery = (edit.text, edit.cursor)
				parent.text = edit.text
			}
		}

		func sync(isShowing: Bool) {
			guard let field else { return }
			guard isShowing, field.window != nil else {
				popover?.close()
				popover = nil
				return
			}
			if popover == nil {
				let popover = NSPopover.raised { _ in
					TagSuggestionList(model: parent.completion) { [weak self] in self?.accept($0) }
				}
				popover.behavior = .applicationDefined
				popover.animates = false
				popover.show(relativeTo: field.bounds, of: field, preferredEdge: .maxY)
				self.popover = popover
			}
		}
	}
}

/// The tags under the field, as Actual lists them: each a chip, a "Create tag"
/// row last when the word isn't a tag yet.
private struct TagSuggestionList: View {
	let model: TagCompletionModel
	let choose: (Int) -> Void

	var body: some View {
		ScrollViewReader { proxy in
			ScrollView {
				VStack(alignment: .leading, spacing: 0) {
					ForEach(Array(model.items.enumerated()), id: \.offset) { index, item in
						row(item)
							.padding(.horizontal, Spacing.s2)
							.padding(.vertical, Spacing.s1)
							.frame(maxWidth: .infinity, alignment: .leading)
							.background(index == model.highlighted ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.clear))
							.selectionOutline(index == model.highlighted)
							.contentShape(.rect)
							.onHover { if $0 { model.highlight(index) } }
							.onTapGesture { choose(index) }
							.accessibilityElement(children: .combine)
							.accessibilityAddTraits(index == model.highlighted ? [.isButton, .isSelected] : .isButton)
							.accessibilityIdentifier("tagSuggestion.\(item.name)")
					}
				}
			}
			.onChange(of: model.highlighted) { _, index in proxy.scrollTo(index) }
		}
		.frame(width: 240)
		.frame(maxHeight: 180)
		.fixedSize(horizontal: false, vertical: true)
		.accessibilityIdentifier("tagSuggestions")
	}

	@ViewBuilder private func row(_ item: TagCompletionModel.Item) -> some View {
		switch item {
		case .existing(let tag):
			TagChip(name: tag.name, color: tag.color, hidden: false, font: .text(.body, weight: .medium))
		case .create(let name):
			HStack(spacing: Spacing.s2) {
				Image(systemName: "plus").imageScale(.small).foregroundStyle(.textSecondary)
				Text("Create tag").font(.text(.caption)).foregroundStyle(.textSecondary)
				TagChip(name: name, color: nil, font: .text(.body, weight: .medium))
			}
		}
	}
}
