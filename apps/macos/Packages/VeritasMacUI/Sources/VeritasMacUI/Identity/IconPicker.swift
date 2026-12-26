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
	@State private var hasMoreBelow = false
	@FocusState private var focus: Field?
	@Environment(\.dismissTakeover) private var dismiss

	private enum Field: Hashable {
		case emoji
		case symbols
	}

	static let columns = 10
	/// Half a row shows at the bottom, so it reads as more to scroll to.
	static let gridHeight: CGFloat = 280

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
			if groups.isEmpty {
				EmptyState(IconWords.noMatch(model.query), symbol: "magnifyingglass") {
					Button("Clear Search") { model.query = "" }.buttonStyle(.secondary)
				}
				.frame(maxWidth: .infinity)
				.frame(height: Self.gridHeight)
			} else {
				ScrollViewReader { scroller in
					ScrollView {
						VStack(alignment: .leading, spacing: Spacing.s4) {
							ForEach(groups) { group in
								VStack(alignment: .leading, spacing: Spacing.s2) {
									Text(group.name)
										.font(.text(.caption, weight: .medium))
										.foregroundStyle(.textSecondary)
										.accessibilityAddTraits(.isHeader)
									Grid(alignment: .leading, horizontalSpacing: Spacing.s2, verticalSpacing: Spacing.s2) {
										ForEach(GridSteps(lanes: [Self.drawable(group)], columns: Self.columns).rows, id: \.self) { row in
											GridRow {
												ForEach(row, id: \.self) { name in symbol(name, in: group) }
											}
										}
									}
								}
							}
						}
						.padding(Spacing.s1)
						.frame(maxWidth: .infinity, alignment: .leading)
					}
					.padding(.horizontal, -Spacing.s1)
					.frame(height: Self.gridHeight)
					.onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY < $0.contentSize.height - 1 } action: { _, more in hasMoreBelow = more }
					.overlay(alignment: .bottom) {
						if hasMoreBelow { Rectangle().fill(Color.separator).frame(height: 1) }
					}
					.focusable()
					.focusEffectDisabled()
					.focused($focus, equals: .symbols)
					.onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
						let steps = GridSteps(lanes: groups.map(Self.drawable), columns: Self.columns)
						if let next = steps.next(press.key, from: chosenSymbol) {
							model.choose(.icon(next))
							scroller.scrollTo(next)
						}
						return .handled
					}
					.onAppear { if let chosenSymbol { scroller.scrollTo(chosenSymbol, anchor: .center) } }
				}
			}
		}
	}

	private static func drawable(_ group: IconGroup) -> [String] {
		group.icons.map(\.symbol).filter(GoalIcon.isDrawable)
	}

	private var chosenSymbol: String? {
		if case .icon(let icon) = model.choice { icon } else { nil }
	}

	@ViewBuilder private func symbol(_ name: String, in group: IconGroup) -> some View {
		let isChosen = model.choice == .icon(name)
		let word = group.icons.first { $0.symbol == name }?.word ?? ""
		Button {
			focus = .symbols
			model.choose(.icon(name))
		} label: {
			IconTile(icon: .icon(name), name: word, size: Size.iconTileLarge)
				.modifier(ChoiceRing(isChosen: isChosen))
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.id(name)
		.help(word)
		.accessibilityLabel(word)
		.accessibilityAddTraits(isChosen ? .isSelected : [])
		.accessibilityIdentifier("iconPicker.symbol.\(name)")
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
