import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A note's Markdown laid out as Actual shows it in a note popover.
struct NoteContent: View {
	let note: String
	@Environment(\.tagDirectory) private var tags
	@Environment(\.setTagColor) private var setTagColor

	private var tagNames: [String] {
		var seen = Set<String>()
		return parseNotes(text: note).compactMap { segment in
			if case .tag(let name) = segment, seen.insert(name).inserted { return name }
			return nil
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			ForEach(NoteMarkdown.blocks(note)) { block in
				row(block)
			}
		}
		.font(.text(.body))
		.frame(maxWidth: 350, alignment: .leading)
		.fixedSize(horizontal: false, vertical: true)
		.padding(Spacing.s3)
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("note.content")
		.contextMenu {
			if let setTagColor {
				ForEach(tagNames, id: \.self) { name in
					TagColorMenu(tag: name, current: tags.color(of: name)) { setTagColor(name, $0) }
				}
			}
		}
	}

	@ViewBuilder private func row(_ block: NoteBlock) -> some View {
		switch block.kind {
		case .paragraph:
			NoteText(text: block.text)
		case .heading(let level):
			NoteText(text: block.text)
				.font(.text(level == 1 ? .heading : .body, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
		case .bullet(let depth):
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				Text("•").foregroundStyle(.textSecondary)
				NoteText(text: block.text)
			}
			.padding(.leading, CGFloat(depth - 1) * Spacing.s4)
		case .numbered(let ordinal, let depth):
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				Text("\(ordinal).").foregroundStyle(.textSecondary).monospacedDigit()
				NoteText(text: block.text)
			}
			.padding(.leading, CGFloat(depth - 1) * Spacing.s4)
		case .quote:
			NoteText(text: block.text)
				.foregroundStyle(.textSecondary)
				.padding(.leading, Spacing.s3)
				.overlay(alignment: .leading) { Rectangle().fill(Color.edgeControl).frame(width: 3) }
		case .code:
			Text(block.text)
				.font(.mono(.caption))
				.padding(Spacing.s2)
				.frame(maxWidth: .infinity, alignment: .leading)
				.background(.surfaceHover, in: .rect(cornerRadius: Radius.field))
		case .rule:
			Divider()
		}
	}
}

/// One block's text with its inline Markdown. Each `#tag` is a colored chip.
struct NoteText: View {
	let text: AttributedString
	@Environment(\.tagDirectory) private var tags

	var body: some View {
		inline
			.frame(maxWidth: .infinity, alignment: .leading)
			.accessibilityLabel(String(text.characters))
	}

	private var inline: Text {
		let font = NSFont.systemFont(ofSize: TextSize.body.rawValue)
		var result = Text("")
		for run in text.runs {
			let slice = String(text[run.range].characters)
			for segment in parseNotes(text: slice) {
				switch segment {
				case .text(let content):
					var piece = AttributedString(content)
					piece.mergeAttributes(run.attributes)
					result = result + Text(piece)
				case .tag(let name):
					let image = MainActor.assumeIsolated {
						TagChipImage.image(name: name, color: tags.color(of: name), hidden: tags.isHidden(name), font: font)
					}
					result = result + Text(Image(nsImage: image)).baselineOffset(-3)
				}
			}
		}
		return result
	}
}

/// The small mark on anything that has a note. Hovering shows the note
/// rendered; clicking edits it.
struct NoteIndicator: View {
	let note: String
	let edit: () -> Void
	@State private var overMark = false
	@State private var overPopover = false
	@State private var isShown = false

	private var wantsPopover: Bool { overMark || overPopover }

	var body: some View {
		Image(systemName: "text.alignleft")
			.imageScale(.small)
			.foregroundStyle(.textTertiary)
			.padding(Spacing.s1)
			.contentShape(.rect)
			.onTapGesture {
				isShown = false
				edit()
			}
			.onContinuousHover { overMark = $0 != .ended }
		.task(id: wantsPopover) {
			try? await Task.sleep(for: .milliseconds(wantsPopover ? 350 : 200))
			guard !Task.isCancelled else { return }
			isShown = wantsPopover
		}
		.popover(isPresented: $isShown, arrowEdge: .bottom) {
			NoteContent(note: note)
				.onContinuousHover { overPopover = $0 != .ended }
		}
		.accessibilityElement(children: .ignore)
		.accessibilityAddTraits(.isButton)
		.accessibilityLabel("Note")
		.accessibilityValue(note)
		.accessibilityHint("Edit note")
		.accessibilityAction { edit() }
		.accessibilityIdentifier("note.indicator")
	}
}
