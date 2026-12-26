import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasDesign
import VeritasKit

/// Picks a symbol, an emoji, a picture or the first letter (design/components.md, `IconPicker`).
/// The preview changes at once and nothing is kept until Save. `save` answers nil once saved, else the core's refusal, empty when an alert already says it.
struct IconPicker: View {
	@State private var model: IconPickerModel
	let name: String
	let save: (IconChoice) async -> String?
	@State private var isChoosingFile = false
	@State private var isDropTargeted = false
	@FocusState private var focus: Field?
	@Environment(\.dismissTakeover) private var dismiss

	private enum Field: Hashable {
		case emoji
		case symbol(String)
	}

	static let columns = 10
	static let gridHeight: CGFloat = 5 * (Size.iconTileLarge + Spacing.s3)

	init(name: String, icon: IconChoice, model: IconPickerModel? = nil, save: @escaping (IconChoice) async -> String?) {
		self.name = name
		self.save = save
		_model = State(initialValue: model ?? IconPickerModel(icon))
	}

	var body: some View {
		TakeoverDialog(name.isEmpty ? IconWords.titleWithoutName : IconWords.title(name)) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				preview
				Picker("Icon", selection: $model.tab) {
					ForEach(IconPickerModel.Tab.allCases, id: \.self) { tab in
						Text(IconWords.tab(tab)).tag(tab)
					}
				}
				.segmentedChoice()
				.frame(maxWidth: .infinity)
				.accessibilityIdentifier("iconPicker.tab")
				Group {
					switch model.tab {
					case .symbol: symbols
					case .emoji: emoji
					case .image: picture
					}
				}
				.frame(height: Self.gridHeight + Size.control + Spacing.s3, alignment: .top)
				if let problem = model.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("iconPicker.problem")
				}
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("iconPicker.cancel")
			Button("Save") { Task { await keep() } }
				.buttonStyle(.primary)
				.keyboardShortcut(.return, modifiers: .command)
				.disabled(model.isReading)
				.accessibilityIdentifier("iconPicker.save")
		}
		.onPasteCommand(of: [.png, .tiff, .jpeg, .heic, .fileURL], perform: paste)
		.fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.image]) { result in
			guard case .success(let file) = result else { return }
			Task { await model.takeImage(at: file) }
		}
		.tracksUnsavedEdits([model.choice])
		.containerIdentifier("sheet.iconPicker")
	}

	private var preview: some View {
		HStack(spacing: Spacing.s3) {
			IconTile(icon: model.choice, name: name, size: Size.iconTileLarge)
			IconTile(icon: model.choice, name: name)
			VStack(alignment: .leading, spacing: Spacing.s0) {
				if !name.isEmpty {
					Text(name)
						.font(.text(.heading, weight: .semibold))
						.lineLimit(2)
				}
				Button(IconWords.useLetter) { model.choose(.letter) }
					.buttonStyle(.ghost)
					.controlSize(.small)
					.padding(.leading, -Spacing.s2)
					.disabled(model.choice == .letter)
					.accessibilityIdentifier("iconPicker.letter")
			}
		}
	}

	// MARK: Symbols

	private var symbols: some View {
		let groups = IconCatalog.matching(model.query)
		return VStack(alignment: .leading, spacing: Spacing.s3) {
			SearchField(IconWords.search, text: $model.query, identifier: "iconPicker.search")
			ScrollView {
				if groups.isEmpty {
					Text(IconWords.noMatch(model.query))
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				LazyVStack(alignment: .leading, spacing: Spacing.s4) {
					ForEach(groups) { group in
						VStack(alignment: .leading, spacing: Spacing.s2) {
							Text(group.name)
								.font(.text(.caption, weight: .medium))
								.foregroundStyle(.textSecondary)
								.accessibilityAddTraits(.isHeader)
							LazyVGrid(columns: Array(repeating: GridItem(.fixed(Size.iconTileLarge), spacing: Spacing.s3), count: Self.columns), alignment: .leading, spacing: Spacing.s3) {
								ForEach(group.icons.filter { GoalIcon.isDrawable($0.symbol) }) { icon in
									symbol(icon)
								}
							}
						}
					}
				}
				.padding(Spacing.s1)
				.onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in move(press.key, in: groups) }
			}
			.frame(height: Self.gridHeight)
		}
	}

	private func symbol(_ icon: CatalogIcon) -> some View {
		let isChosen = model.choice == .icon(icon.symbol)
		return Button { model.choose(.icon(icon.symbol)) } label: {
			IconTile(icon: .icon(icon.symbol), name: icon.word, size: Size.iconTileLarge)
				.modifier(ChoiceRing(isChosen: isChosen))
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.focusable()
		.focused($focus, equals: .symbol(icon.symbol))
		.onKeyPress(.return) {
			model.choose(.icon(icon.symbol))
			return .handled
		}
		.help(icon.word)
		.accessibilityLabel(icon.word)
		.accessibilityAddTraits(isChosen ? .isSelected : [])
		.accessibilityIdentifier("iconPicker.symbol.\(icon.symbol)")
	}

	/// Across the drawn rows: each group starts its own, so up and down keep the column where they can.
	private func move(_ key: KeyEquivalent, in groups: [IconGroup]) -> KeyPress.Result {
		guard case .symbol(let current) = focus else { return .ignored }
		let rows = groups.flatMap { group in
			let names = group.icons.map(\.symbol).filter(GoalIcon.isDrawable)
			return stride(from: 0, to: names.count, by: Self.columns).map { Array(names[$0..<min($0 + Self.columns, names.count)]) }
		}
		guard let row = rows.firstIndex(where: { $0.contains(current) }), let column = rows[row].firstIndex(of: current) else { return .ignored }
		let flat = rows.flatMap(\.self)
		let next: String? = switch key {
		case .leftArrow: flat.firstIndex(of: current).flatMap { flat[safe: $0 - 1] }
		case .rightArrow: flat.firstIndex(of: current).flatMap { flat[safe: $0 + 1] }
		case .upArrow: rows[safe: row - 1].map { $0[min(column, $0.count - 1)] }
		default: rows[safe: row + 1].map { $0[min(column, $0.count - 1)] }
		}
		if let next { focus = .symbol(next) }
		return .handled
	}

	// MARK: Emoji

	private var emoji: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			HStack(spacing: Spacing.s2) {
				TextField("Emoji", text: $model.emojiText)
					.veritasField()
					.frame(width: 90)
					.focused($focus, equals: .emoji)
					.accessibilityIdentifier("iconPicker.emoji")
				Button("Emoji & Symbols") {
					focus = .emoji
					NSApp.orderFrontCharacterPalette(nil)
				}
				.buttonStyle(.secondary)
				.accessibilityIdentifier("iconPicker.palette")
			}
			if !model.recentEmoji.isEmpty {
				VStack(alignment: .leading, spacing: Spacing.s2) {
					Text(IconWords.recent)
						.font(.text(.caption, weight: .medium))
						.foregroundStyle(.textSecondary)
					HStack(spacing: Spacing.s3) {
						ForEach(model.recentEmoji, id: \.self) { emoji in
							Button { model.choose(.icon(emoji)) } label: {
								IconTile(icon: .icon(emoji), name: "", size: Size.iconTileLarge)
									.modifier(ChoiceRing(isChosen: model.choice == .icon(emoji)))
									.contentShape(.rect)
							}
							.buttonStyle(.plain)
							.accessibilityLabel(emoji)
							.accessibilityAddTraits(model.choice == .icon(emoji) ? .isSelected : [])
						}
					}
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	// MARK: Picture

	private var picture: some View {
		VStack(spacing: Spacing.s3) {
			Text(IconWords.dropHere)
				.font(.text(.body))
				.foregroundStyle(.textSecondary)
			Button(IconWords.chooseImage) { isChoosingFile = true }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("iconPicker.chooseImage")
		}
		.frame(maxWidth: .infinity)
		.frame(height: 120)
		.background(isDropTargeted ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.surfaceControl), in: .rect(cornerRadius: Radius.control))
		.overlay {
			RoundedRectangle(cornerRadius: Radius.control)
				.strokeBorder(isDropTargeted ? Color.focusRing : .edgeControl, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
		}
		.onDrop(of: [.image, .fileURL], isTargeted: $isDropTargeted) { providers in
			paste(providers)
			return !providers.isEmpty
		}
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("iconPicker.drop")
	}

	private func paste(_ providers: [NSItemProvider]) {
		guard let provider = providers.first else { return }
		if provider.canLoadObject(ofClass: URL.self) {
			_ = provider.loadObject(ofClass: URL.self) { url, _ in
				guard let url, url.isFileURL else { return }
				Task { @MainActor in await model.takeImage(at: url) }
			}
		} else {
			provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
				guard let data else { return }
				Task { @MainActor in await model.takeImage(data) }
			}
		}
	}

	private func keep() async {
		if let problem = await save(model.choice) {
			model.problem = problem.isEmpty ? nil : problem
		} else {
			model.remember()
			dismiss()
		}
	}
}

private struct ChoiceRing: ViewModifier {
	let isChosen: Bool

	func body(content: Content) -> some View {
		content.overlay {
			RoundedRectangle(cornerRadius: Radius.control + 4, style: .continuous)
				.strokeBorder(isChosen ? Color.focusRing : .clear, lineWidth: 2)
				.padding(-4)
		}
	}
}
