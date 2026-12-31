import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What the register's Notes column needs from the screen: the tags to draw
/// as chips and what a right-click or a click on a note can do.
struct RegisterNotesContext {
	var tags = TagDirectory.empty
	var edit: (RegisterRow) -> Void = { _ in }
	var setTagColor: (String, String?) -> Void = { _, _ in }
	/// What the "Change Color…" popover edits.
	var tagColor: (String) -> TagColorModel? = { _ in nil }
	var manageTags: () -> Void = {}
	var isReadOnly = false
}

/// A note as one line of text with its tags drawn as chips.
@MainActor
enum RegisterNotesText {
	private static let font = NSFont.systemFont(ofSize: TextSize.body.rawValue)

	struct Chip {
		let name: String
		let span: ClosedRange<CGFloat>
	}

	/// An amount we worked out says so first, until the bank confirms it.
	static func shown(_ row: RegisterRow) -> String {
		let notes = row.notes ?? ""
		guard row.isUnconfirmedEstimate else { return notes }
		return notes.isEmpty ? InterestWords.estimate : "\(InterestWords.estimate) · \(notes)"
	}

	static func attributed(_ notes: String, tags: TagDirectory) -> NSAttributedString {
		let result = NSMutableAttributedString()
		for segment in parseNotes(text: notes) {
			switch segment {
			case .text(let content):
				result.append(NSAttributedString(string: oneLine(content), attributes: [.font: font, .foregroundColor: ColorToken.textSecondary.nsColor]))
			case .tag(let name):
				result.append(TagChipImage.attachment(name: name, color: tags.color(of: name), hidden: tags.isHidden(name), font: font))
			}
		}
		return result
	}

	/// Where each chip sits along the line, for a right-click.
	static func chips(_ notes: String, tags: TagDirectory) -> [Chip] {
		var x: CGFloat = 0
		var chips: [Chip] = []
		for segment in parseNotes(text: notes) {
			switch segment {
			case .text(let content):
				x += NSAttributedString(string: oneLine(content), attributes: [.font: font]).size().width
			case .tag(let name):
				let width = TagChipImage.image(name: name, color: tags.color(of: name), hidden: tags.isHidden(name), font: font).size.width
				chips.append(Chip(name: name, span: x...(x + width)))
				x += width
			}
		}
		return chips
	}

	private static func oneLine(_ text: String) -> String {
		text.replacingOccurrences(of: "\n", with: " ")
	}
}

/// Shows a note's rendered popover while the pointer rests on the cell's mark.
@MainActor
final class NoteHover {
	static let shared = NoteHover()
	private var popover: NSPopover?
	private var overMark = false
	private var overPopover = false
	private var pending: Task<Void, Never>?

	func markEntered(note: String, tags: TagDirectory, setTagColor: ((String, String?) -> Void)?, in view: NSView) {
		overMark = true
		schedule { [weak self, weak view] in
			guard let self, let view, view.window != nil else { return }
			self.show(note: note, tags: tags, setTagColor: setTagColor, in: view)
		}
	}

	func markExited() {
		overMark = false
		schedule { [weak self] in self?.close() }
	}

	func close() {
		pending?.cancel()
		popover?.close()
		popover = nil
		overPopover = false
	}

	private func schedule(_ action: @escaping @MainActor () -> Void) {
		pending?.cancel()
		let showing = overMark
		pending = Task { @MainActor [weak self] in
			try? await Task.sleep(for: .milliseconds(showing ? 350 : 200))
			guard !Task.isCancelled, let self, self.overMark == showing, !self.overPopover || showing else { return }
			action()
		}
	}

	private func show(note: String, tags: TagDirectory, setTagColor: ((String, String?) -> Void)?, in view: NSView) {
		popover?.close()
		let popover = NSPopover.raised { _ in
			NoteContent(note: note)
				.environment(\.tagDirectory, tags)
				.environment(\.setTagColor, setTagColor)
				.onHover { [weak self] inside in
					self?.overPopover = inside
					if !inside { self?.markExited() }
				}
		}
		popover.behavior = .applicationDefined
		popover.animates = false
		popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
		self.popover = popover
	}
}

/// The small note mark at the end of a Notes cell.
final class NoteMarkView: NSImageView {
	var note = ""
	var tags = TagDirectory.empty
	var setTagColor: ((String, String?) -> Void)?
	var clicked: () -> Void = {}

	override init(frame: NSRect) {
		super.init(frame: frame)
		image = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "Note")
		symbolConfiguration = .init(pointSize: 11, weight: .regular)
		contentTintColor = ColorToken.textTertiary.nsColor
		addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow], owner: self))
	}

	required init?(coder: NSCoder) { nil }

	override func mouseEntered(with event: NSEvent) {
		MainActor.assumeIsolated { NoteHover.shared.markEntered(note: note, tags: tags, setTagColor: setTagColor, in: self) }
	}

	override func mouseExited(with event: NSEvent) {
		MainActor.assumeIsolated { NoteHover.shared.markExited() }
	}

	override func mouseDown(with event: NSEvent) {
		MainActor.assumeIsolated { NoteHover.shared.close() }
		clicked()
	}
}

/// The popover behind "Change Color…" on a chip.
@MainActor
enum TagColorPopover {
	static func show(_ model: TagColorModel, relativeTo rect: NSRect, of view: NSView) {
		let popover = NSPopover.raised { popover in
			TagColorPicker(model: model) { [weak popover] in popover?.close() }
		}
		popover.behavior = .transient
		popover.animates = false
		let closing = NotificationCenter.default.notifications(named: NSPopover.didCloseNotification, object: popover).map { _ in }
		Task {
			for await _ in closing {
				await model.leave()
				break
			}
		}
		popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
	}
}
