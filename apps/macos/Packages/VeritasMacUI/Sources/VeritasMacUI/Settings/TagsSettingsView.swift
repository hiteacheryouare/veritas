import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Settings › Tags, which does what Actual's tag page does.
struct TagsSettingsView: View {
	@State private var model: TagManagerModel
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	init(workspace: WorkspaceModel) {
		_model = State(initialValue: TagManagerModel(workspace: workspace))
	}

	init(model: TagManagerModel) {
		_model = State(initialValue: model)
	}

	private var isSearching: Bool { !model.search.trimmingCharacters(in: .whitespaces).isEmpty }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			controls
			if let found = model.found {
				Text(TagWords.discovered(found))
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("tags.found")
			}
			if model.draft != nil { NewTagCard(model: model) }
			if !model.tags.isEmpty {
				list
			} else if model.hasLoaded {
				nothing
			}
		}
		.settingsPage()
		.task(id: model.reading) { await model.load() }
		.onAppear { model.workspace.isManagingTags = true }
		.onDisappear { model.workspace.isManagingTags = false }
		.containerIdentifier("settings.tags")
	}

	private var controls: some View {
		@Bindable var model = model
		return HStack(spacing: Spacing.s2) {
			if model.offersSearch {
				SearchField(TagWords.filter, text: $model.search, identifier: "tags.search")
					.frame(maxWidth: 220)
			}
			Spacer(minLength: 0)
			Button(TagWords.add) { Task { await model.startAdding() } }
				.buttonStyle(.secondary)
				.disabled(model.isReadOnly)
				.accessibilityIdentifier("tags.add")
				.settingsTarget("tags.add")
			MoreMenu(TagWords.more, identifier: "tags.more") {
				Toggle(TagWords.showHidden, isOn: $model.showsHidden)
				Button(TagWords.discover, action: discover)
					.disabled(model.isReadOnly)
			}
			.settingsTarget("tags.more")
		}
	}

	private var list: some View {
		GroupedRows {
			if model.selection.isEmpty {
				header
			} else {
				SelectedTagsBar(model: model, delete: delete)
			}
			LazyVStack(spacing: 0) {
				ForEach(model.tags, id: \.id) { tag in
					Divider().padding(.leading, Spacing.s4)
					TagRow(tag: tag, model: model, delete: delete)
				}
			}
		}
	}

	private var header: some View {
		HStack(spacing: Spacing.s3) {
			SelectAllTags(model: model)
			Text(TagWords.nameColumn)
				.frame(width: TagColumns.name, alignment: .leading)
			Text(TagWords.descriptionColumn)
				.frame(maxWidth: .infinity, alignment: .leading)
			Text(TagWords.countColumn)
			Color.clear.frame(width: TagColumns.more, height: 1)
		}
		.font(.text(.caption))
		.foregroundStyle(.textSecondary)
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: Size.row)
	}

	@ViewBuilder private var nothing: some View {
		if isSearching {
			Text(TagWords.noMatch(model.search))
				.foregroundStyle(.textSecondary)
				.frame(maxWidth: .infinity)
				.padding(.top, Spacing.s6)
				.accessibilityIdentifier("tags.noMatch")
		} else if model.hidesEveryTag {
			EmptyState(TagWords.allHiddenMessage, symbol: "number") {
				Button(TagWords.showHidden) { model.showsHidden = true }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("tags.empty.showHidden")
			}
			.frame(maxWidth: .infinity)
		} else {
			EmptyState(DelightWords.Empty.tagsTitle, symbol: "number", message: DelightWords.Empty.tagsMessage) {
				Button(TagWords.discover, action: discover)
					.buttonStyle(.secondary)
					.disabled(model.isReadOnly)
					.accessibilityIdentifier("tags.empty.discover")
			}
			.frame(maxWidth: .infinity)
		}
	}

	private func delete(_ tags: [ListedTag]) {
		Task {
			await model.delete(tags) { toasts?.offerUndo(TagWords.deleted(tags.map(\.name)), in: model.workspace, step: $0) }
		}
	}

	private func discover() {
		Task {
			guard let found = await model.discover() else { return }
			AccessibilityNotification.Announcement(TagWords.discovered(found)).post()
		}
	}
}

private enum TagColumns {
	static let name: CGFloat = 168
	static let more: CGFloat = 24
}

private struct SelectAllTags: View {
	let model: TagManagerModel

	var body: some View {
		Toggle(TagWords.selectAll, isOn: Binding(get: { model.hasSelectedAll }, set: { _ in model.toggleAll() }))
			.labelsHidden()
			.toggleStyle(.checkbox).veritasToggle()
			.help(TagWords.selectAll)
			.accessibilityIdentifier("tags.selectAll")
	}
}

/// Takes the header's place while anything is selected, so no row moves.
private struct SelectedTagsBar: View {
	let model: TagManagerModel
	let delete: ([ListedTag]) -> Void

	var body: some View {
		let tags = model.selected
		HStack(spacing: Spacing.s2) {
			SelectAllTags(model: model)
				.padding(.trailing, Spacing.s1)
			Text(TagWords.selected(tags.count))
				.font(.text(.body, weight: .semibold))
				.accessibilityIdentifier("tags.selected")
			Spacer(minLength: Spacing.s2)
			Group {
				if tags.count == 1 {
					Button(TagWords.rename) { Task { await model.edit(.name(tags[0].id)) } }
						.accessibilityIdentifier("tags.selected.rename")
				}
				Button(TagWords.hide) { Task { await model.setHidden(tags, true) } }
					.accessibilityIdentifier("tags.selected.hide")
				Button(TagWords.show) { Task { await model.setHidden(tags, false) } }
					.accessibilityIdentifier("tags.selected.unhide")
				Button(TagWords.delete, role: .destructive) { delete(tags) }
					.accessibilityIdentifier("tags.selected.delete")
			}
			.buttonStyle(.secondary)
			.controlSize(.small)
			.disabled(model.isReadOnly)
		}
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: Size.row)
	}
}

private struct TagRow: View {
	let tag: ListedTag
	let model: TagManagerModel
	let delete: ([ListedTag]) -> Void
	@State private var choosing: TagColorModel?

	private var isNaming: Bool { model.editing == .name(tag.id) }
	private var isDescribing: Bool { model.editing == .description(tag.id) }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			HStack(spacing: Spacing.s3) {
				Toggle(
					TagWords.select(tag.name),
					isOn: Binding(
						get: { model.selection.contains(tag.id) },
						set: { _ in model.toggle(tag.id, extending: NSApp.currentEvent?.modifierFlags.contains(.shift) == true) }
					)
				)
				.labelsHidden()
				.toggleStyle(.checkbox).veritasToggle()
				.accessibilityIdentifier("tag.select.\(tag.name)")
				name
					.frame(width: TagColumns.name, alignment: .leading)
				description
					.frame(maxWidth: .infinity, alignment: .leading)
				Text(tag.count.formatted())
					.monospacedDigit()
					.foregroundStyle(.textSecondary)
					.accessibilityLabel(TagWords.transactions(tag.count))
				MoreMenu(TagWords.moreFor(tag.name), identifier: "tag.more.\(tag.name)") { menu }
					.frame(width: TagColumns.more)
			}
			if isNaming || isDescribing, let problem = model.problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("tags.problem")
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s1)
		.frame(minHeight: Size.row)
		.contentShape(.rect)
		.contextMenu { menu }
		.onDisappear(perform: leaveColor)
	}

	@ViewBuilder private var name: some View {
		if isNaming {
			TagTextField(label: TagWords.newName(for: tag.name), prompt: nil, field: .name(tag.id), model: model)
				.accessibilityIdentifier("tag.nameField")
		} else {
			Button {
				choosing = model.colorModel(for: tag)
			} label: {
				TagChip(name: tag.name, color: tag.color, hidden: tag.hidden)
					.lineLimit(1)
			}
			.buttonStyle(.plain)
			.disabled(model.isReadOnly)
			.help(TagWords.changeColor)
			.accessibilityLabel(TagWords.changeColor(of: tag.name))
			.accessibilityIdentifier("tag.\(tag.name)")
			.veritasPopover(item: Binding(get: { choosing }, set: { if $0 == nil { leaveColor() } })) { color in
				TagColorPicker(model: color) { if choosing === color { choosing = nil } }
			}
		}
	}

	@ViewBuilder private var description: some View {
		if isDescribing {
			TagTextField(label: TagWords.description(of: tag.name), prompt: TagWords.noDescription, field: .description(tag.id), model: model)
				.accessibilityIdentifier("tag.descriptionField")
		} else {
			Button { Task { await model.edit(.description(tag.id)) } } label: {
				Text(tag.description ?? TagWords.noDescription)
					.foregroundStyle(tag.description == nil ? .textTertiary : .textPrimary)
					.lineLimit(1)
					.frame(maxWidth: .infinity, alignment: .leading)
					.opacity(tag.hidden ? 0.5 : 1)
					.contentShape(.rect)
			}
			.buttonStyle(.plain)
			.disabled(model.isReadOnly)
			.help(tag.description ?? "")
			.accessibilityLabel(TagWords.description(of: tag.name))
			.accessibilityValue(tag.description ?? TagWords.noDescription)
			.accessibilityIdentifier("tag.description.\(tag.name)")
		}
	}

	@ViewBuilder private var menu: some View {
		let tags = model.targets(of: tag)
		Group {
			if tags.count == 1 {
				Button(TagWords.rename) { Task { await model.edit(.name(tag.id)) } }
			}
			if tag.hidden {
				Button(TagWords.show(tags.count)) { Task { await model.setHidden(tags, false) } }
			} else {
				Button(TagWords.hide(tags.count)) { Task { await model.setHidden(tags, true) } }
			}
		}
		.disabled(model.isReadOnly)
		Button(TagWords.showTransactions) { Task { await model.showTransactions(tag) } }
		Divider()
		Button(TagWords.delete(tags.count), role: .destructive) { delete(tags) }
			.disabled(model.isReadOnly)
	}

	/// The picker went away without its own keys or buttons, such as by a click outside it or on another tag.
	private func leaveColor() {
		guard let color = choosing else { return }
		choosing = nil
		Task { await color.leave() }
	}
}

/// A tag's name or description as a field in its row: Return, clicking away or leaving the page saves, Esc keeps the old text.
private struct TagTextField: View {
	let label: String
	let prompt: String?
	let field: TagManagerModel.Field
	@Bindable var model: TagManagerModel
	@FocusState private var isFocused: Bool

	var body: some View {
		TextField(label, text: $model.text, prompt: prompt.map { Text($0) })
			.veritasField(hasProblem: model.problem != nil)
			.focused($isFocused)
			.onSubmit(save)
			.onKeyPress(.escape) {
				model.stopEditing()
				return .handled
			}
			.onExitCommand { model.stopEditing() }
			.onChange(of: isFocused) { _, focused in
				if !focused { save() }
			}
			.onDisappear(perform: save)
			.focusOnAppear($isFocused)
			.accessibilityLabel(label)
	}

	private func save() {
		Task { await model.save(field) }
	}
}

private struct NewTagCard: View {
	@Bindable var model: TagManagerModel
	@State private var choosing: TagColorModel?
	@FocusState private var isNaming: Bool

	private var name: Binding<String> {
		Binding(get: { model.draft?.name ?? "" }, set: { model.draft?.name = $0 })
	}

	private var description: Binding<String> {
		Binding(get: { model.draft?.description ?? "" }, set: { model.draft?.description = $0 })
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			HStack(spacing: Spacing.s3) {
				TextField(TagWords.newName, text: name)
					.veritasField(hasProblem: model.draftProblem != nil)
					.focused($isNaming)
					.frame(width: TagColumns.name)
					.accessibilityIdentifier("tags.new.name")
				TextField(TagWords.newDescription, text: description)
					.veritasField()
					.accessibilityIdentifier("tags.new.description")
			}
			.onSubmit(add)
			.onKeyPress(.escape) {
				model.stopAdding()
				return .handled
			}
			.onExitCommand { model.stopAdding() }
			if let problem = model.draftProblem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("tags.new.problem")
			}
			HStack(spacing: Spacing.s2) {
				Button { choosing = model.draftColorModel() } label: {
					HStack(spacing: Spacing.s2) {
						Text(TagWords.chooseColor)
						TagChip(name: shownName, color: model.draft?.color)
							.lineLimit(1)
							.frame(maxWidth: TagColumns.name, alignment: .leading)
							.fixedSize(horizontal: true, vertical: false)
					}
				}
				.buttonStyle(.plain)
				.accessibilityLabel(TagWords.chooseColor)
				.accessibilityIdentifier("tags.new.color")
				.veritasPopover(item: Binding(get: { choosing }, set: { if $0 == nil { leaveColor() } })) { color in
					TagColorPicker(model: color) { if choosing === color { choosing = nil } }
				}
				Spacer(minLength: Spacing.s2)
				Button(TagWords.cancel) { model.stopAdding() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("tags.new.cancel")
				Button(TagWords.save, action: add)
					.buttonStyle(.primary)
					.disabled(model.draft?.name.isEmpty != false)
					.accessibilityIdentifier("tags.new.add")
			}
		}
		.font(.text(.body))
		.padding(Spacing.s4)
		.cardSurface()
		.disabled(model.isReadOnly)
		.focusOnAppear($isNaming)
		.containerIdentifier("tags.new")
	}

	private var shownName: String {
		let name = model.draft?.name ?? ""
		return name.isEmpty ? TagWords.sampleName : name
	}

	private func leaveColor() {
		guard let color = choosing else { return }
		choosing = nil
		Task { await color.leave() }
	}

	private func add() {
		Task { if await model.add() { isNaming = true } }
	}
}
