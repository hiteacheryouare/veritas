import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

struct TagManagerSheet: View {
	let workspace: WorkspaceModel
	@Environment(\.dismissTakeover) private var dismiss
	@State private var choosing: TagColorModel?

	private var tags: [TagSummary] { workspace.tagDirectory.tags }

	var body: some View {
		TakeoverDialog("Tags") {
			if tags.isEmpty {
				EmptyState(titles: DelightWords.Empty.tagsTitles, symbol: "number", message: DelightWords.Empty.tagsMessage)
			} else {
				VStack(spacing: 0) {
					ForEach(tags, id: \.name) { tag in
						row(tag)
						Divider()
					}
				}
			}
		} footer: {
			Button("Done") { dismiss() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
		}
		.onDisappear(perform: leave)
		.containerIdentifier("sheet.manageTags")
	}

	/// The picker went away without its own keys or buttons, such as by a click outside it or on another tag.
	private func leave() {
		guard let color = choosing else { return }
		choosing = nil
		Task { await color.leave() }
	}

	private func row(_ tag: TagSummary) -> some View {
		HStack(spacing: Spacing.s3) {
			Button {
				leave()
				choosing = TagColorModel(workspace: workspace, tag: tag.name)
			} label: {
				TagChip(name: tag.name, color: tag.color, hidden: tag.hidden)
			}
			.buttonStyle(.plain)
			.help("Change color")
			.accessibilityLabel("#\(tag.name), change color")
			.accessibilityIdentifier("tag.\(tag.name)")
			.veritasPopover(item: Binding(get: { choosing?.tag == tag.name ? choosing : nil }, set: { if $0 == nil, choosing?.tag == tag.name { leave() } })) { color in
				TagColorPicker(model: color) { if choosing === color { choosing = nil } }
			}
			Text(tag.count == 1 ? "1 note" : "\(tag.count) notes")
				.font(.text(.caption))
				.foregroundStyle(Color.textSecondary)
			Spacer()
			Button(tag.hidden ? "Show" : "Hide") {
				Task { await workspace.setTagHidden(tag.name, !tag.hidden) }
			}
			.buttonStyle(.secondary)
			.controlSize(.small)
			.accessibilityIdentifier("tag.hide.\(tag.name)")
			Button(role: .destructive) {
				Task { await workspace.deleteTag(tag.name) }
			} label: {
				Image(systemName: "trash")
			}
			.buttonStyle(.icon)
			.help("Delete tag")
			.accessibilityLabel("Delete #\(tag.name)")
		}
		.padding(.vertical, Spacing.s2)
		.contextMenu {
			Button(tag.hidden ? "Show" : "Hide") { Task { await workspace.setTagHidden(tag.name, !tag.hidden) } }
		}
	}
}
