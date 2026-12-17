import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The pages of a statement packet in the order they print, between the
/// cover and the back page. Drag to reorder; each page is edited beside the list.
struct StatementPacketSheet: View {
	@Bindable var model: StatementPacketModel
	let export: () -> Void
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 0) {
				pageList
					.frame(width: 280)
				Divider()
				editor
					.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			}
			Divider()
			footer
		}
		.frame(width: 780, height: 540)
		.task { await model.loadChoices() }
		.containerIdentifier("statements.packet")
	}

	private var pageList: some View {
		VStack(spacing: 0) {
			Text("Packet for \(model.year.formatted(.number.grouping(.never)))")
				.font(.text(.body, weight: .semibold))
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding([.horizontal, .top], Spacing.s3)
				.padding(.bottom, Spacing.s1)
				.accessibilityIdentifier("statements.packet.year")
			List(selection: $model.selection) {
				fixed("Cover")
				ForEach(model.packet.pages) { page in
					row(page)
						.tag(page.id)
						.contextMenu { Button("Remove") { model.remove(page.id) } }
				}
				.onMove { model.packet.movePages(fromOffsets: $0, toOffset: $1) }
				.onDelete { offsets in offsets.map { model.packet.pages[$0].id }.forEach(model.remove) }
				fixed("Back page")
			}
			.listStyle(.sidebar)
			.onDeleteCommand { if let id = model.selection { model.remove(id) } }
			.accessibilityIdentifier("statements.packet.pages")
			Divider()
			HStack {
				addMenu
				Spacer()
				Button("Reset order") { model.resetLayout() }
					.buttonStyle(.ghost)
					.accessibilityIdentifier("statements.packet.reset")
			}
			.padding(Spacing.s2)
		}
	}

	private func fixed(_ title: String) -> some View {
		Label(title, systemImage: "doc")
			.foregroundStyle(.textTertiary)
			.selectionDisabled()
			.moveDisabled(true)
			.deleteDisabled(true)
	}

	private func row(_ page: PacketPage) -> some View {
		Label(model.isMissing(page) ? "\(page.title) (missing)" : page.title, systemImage: Self.symbol(page))
			.lineLimit(1)
			.foregroundStyle(model.isMissing(page) ? Color.textSecondary : Color.textPrimary)
			.accessibilityIdentifier("statements.packet.page.\(page.id)")
	}

	private static func symbol(_ page: PacketPage) -> String {
		switch page.content {
		case .preface: "text.alignleft"
		case .statement: "list.bullet.rectangle"
		case .custom: "doc.text"
		case .chart: "chart.xyaxis.line"
		}
	}

	private var addMenu: some View {
		Menu {
			Button("Preface") { model.addPreface() }
				.disabled(model.packet.hasPreface)
			Button("Custom page") { model.addCustomPage() }
			Menu("Statement") {
				ForEach(model.packet.missingStatements, id: \.self) { kind in
					Button(kind.documentTitle) { model.add(statement: kind) }
				}
			}
			.disabled(model.packet.missingStatements.isEmpty)
			Menu("Chart") {
				ForEach(model.choices) { choice in
					Button(choice.title) { model.add(chart: choice.chart) }
				}
			}
		} label: {
			Label("Add page", systemImage: "plus")
		}
		.menuStyle(.borderlessButton)
		.fixedSize()
		.accessibilityIdentifier("statements.packet.add")
	}

	@ViewBuilder private var editor: some View {
		if let id = model.selection, let page = model.packet.pages.first(where: { $0.id == id }) {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				switch page.content {
				case .preface:
					Text("Preface").font(.text(.heading, weight: .semibold))
					markdownEditor(text(of: id), label: "Preface text")
				case .custom:
					TextField("Title", text: title(of: id))
						.veritasField()
						.font(.text(.heading, weight: .semibold))
						.accessibilityIdentifier("statements.packet.title")
					markdownEditor(text(of: id), label: "Page text")
				case .statement(let kind):
					Text(kind.documentTitle).font(.text(.heading, weight: .semibold))
					Text("Notes").font(.text(.body, weight: .medium))
					markdownEditor(note(kind), label: "Notes")
				case .chart:
					Text(page.title).font(.text(.heading, weight: .semibold))
					if model.isMissing(page) {
						Text("This card is no longer on the dashboard, so the page is left out of the PDF.")
							.foregroundStyle(.textSecondary)
					}
				}
				Spacer(minLength: 0)
				HStack {
					Spacer()
					Button("Remove page", role: .destructive) { model.remove(id) }
						.buttonStyle(.destructive)
						.accessibilityIdentifier("statements.packet.remove")
				}
			}
			.padding(Spacing.s4)
		} else {
			Text("Select a page")
				.foregroundStyle(.textSecondary)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
	}

	private func markdownEditor(_ text: Binding<String>, label: String) -> some View {
		TextEditor(text: text)
			.font(.text(.body))
			.scrollContentBackground(.hidden)
			.padding(Spacing.s2)
			.background(Color.surfaceField, in: .rect(cornerRadius: Radius.field))
			.overlay { RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.edgeControl) }
			.accessibilityLabel(label)
			.accessibilityIdentifier("statements.packet.text")
	}

	private func text(of id: String) -> Binding<String> {
		Binding(
			get: { model.packet.pages.first { $0.id == id }?.text ?? "" },
			set: { model.packet.setText($0, ofPage: id) }
		)
	}

	private func title(of id: String) -> Binding<String> {
		Binding(
			get: {
				guard case .custom(let title, _)? = model.packet.pages.first(where: { $0.id == id })?.content else { return "" }
				return title
			},
			set: { model.packet.setTitle($0, ofPage: id) }
		)
	}

	private func note(_ kind: StatementKind) -> Binding<String> {
		Binding(get: { model.packet.note(kind) }, set: { model.packet.setNote($0, for: kind) })
	}

	private var footer: some View {
		HStack {
			Spacer()
			Button("Done") { dismiss() }
				.buttonStyle(.secondary)
				.keyboardShortcut(.cancelAction)
				.accessibilityIdentifier("statements.packet.done")
			Button("Export PDF…") { export() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("statements.packet.export")
		}
		.padding(Spacing.s3)
	}
}
