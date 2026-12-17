import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

struct TagManagerSheet: View {
	let workspace: WorkspaceModel
	@Environment(\.dismiss) private var dismiss
	@State private var choosing: String?

	private var tags: [TagSummary] { workspace.tagDirectory.tags }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			Text("Tags")
				.font(.text(.title, weight: .semibold))
			if tags.isEmpty {
				EmptyState("No tags yet", symbol: "number", message: "Type # and a word in a note to tag it. Tags show here.")
			} else {
				ScrollView {
					VStack(spacing: 0) {
						ForEach(tags, id: \.name) { tag in
							row(tag)
							Divider()
						}
					}
				}
				.frame(height: min(CGFloat(tags.count) * 44, 320))
			}
			HStack {
				Spacer()
				Button("Done") { dismiss() }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
			}
		}
		.padding(Spacing.s5)
		.frame(width: 440)
		.containerIdentifier("sheet.manageTags")
	}

	private func row(_ tag: TagSummary) -> some View {
		HStack(spacing: Spacing.s3) {
			Button { choosing = tag.name } label: {
				TagChip(name: tag.name, color: tag.color, hidden: tag.hidden)
			}
			.buttonStyle(.plain)
			.help("Change color")
			.accessibilityLabel("#\(tag.name), change color")
			.accessibilityIdentifier("tag.\(tag.name)")
			.popover(isPresented: Binding(get: { choosing == tag.name }, set: { if !$0 { choosing = nil } })) {
				TagColorPicker(tag: tag.name, current: tag.color) { color in
					Task { await workspace.setTagColor(tag.name, color) }
					choosing = nil
				}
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
