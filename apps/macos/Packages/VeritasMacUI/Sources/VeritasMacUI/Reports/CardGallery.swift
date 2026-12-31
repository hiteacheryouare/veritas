import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Add Card (design/layouts.md §17): browse on the left, look on the right. Each
/// tile draws the card from this budget.
struct CardGallery: View {
	@Bindable var model: CardGalleryModel
	let add: (CardChoice) -> Void
	let customize: (CardChoice) -> Void
	@Environment(\.dismissTakeover) private var dismiss
	@FocusState private var focus: Place?
	@State private var hasChosen = false

	private enum Place: Hashable { case search, tiles }
	private static let columns = 2

	var body: some View {
		HStack(spacing: 0) {
			sidebar
			Divider()
			VStack(spacing: 0) {
				header
				tiles
				Divider()
				footer
			}
		}
		.defaultFocus($focus, .search)
		.onAppear { focus = .search }
		.onChange(of: model.query) { model.settleSelection() }
		.onChange(of: model.group) { model.settleSelection() }
		.containerIdentifier("sheet.cardGallery")
	}

	private var sidebar: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			SearchField(ReportCardWords.searchCards, text: $model.query, identifier: "cardGallery.search")
				.controlSize(.large)
				.focused($focus, equals: .search)
				.onKeyPress(.downArrow) { focus = .tiles; return .handled }
				.onKeyPress(.return) { addChosen(); return .handled }
			VStack(alignment: .leading, spacing: Spacing.s0) {
				ForEach(model.groups, id: \.self) { group in
					GroupRow(title: ReportCardWords.group(group), isSelected: group == model.group && !model.isSearching) {
						model.query = ""
						model.group = group
					}
					.accessibilityIdentifier("cardGallery.group.\(group.rawValue)")
				}
			}
			Spacer(minLength: 0)
		}
		.padding(Spacing.s3)
		.frame(width: Size.sidebar)
		.frame(maxHeight: .infinity)
		.background(.surfaceWindow)
	}

	private var header: some View {
		HStack(spacing: Spacing.s3) {
			Text(model.isSearching ? ReportCardWords.searchResults : ReportCardWords.group(model.group))
				.font(.text(.title, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			Spacer()
			Button { dismiss() } label: { Image(systemName: "xmark").imageScale(.medium) }
				.buttonStyle(.icon)
				.keyboardShortcut(.cancelAction)
				.help(ReportCardWords.closeHelp)
				.accessibilityLabel(ReportCardWords.close)
				.accessibilityIdentifier("cardGallery.close")
		}
		.padding(.leading, Spacing.s5)
		.padding(.trailing, Spacing.s4)
		.frame(height: 56)
	}

	private var tiles: some View {
		ScrollViewReader { scroll in
			ScrollView {
				if model.choices.isEmpty {
					VStack(spacing: Spacing.s2) {
						Text(ReportCardWords.noCards(model.query)).foregroundStyle(.textSecondary)
						Button(ReportCardWords.clearSearch) { model.query = "" }.buttonStyle(.ghost)
					}
					.frame(maxWidth: .infinity)
					.padding(.top, Spacing.s6)
					.accessibilityIdentifier("cardGallery.noResults")
				} else {
					LazyVGrid(columns: Array(repeating: GridItem(.fixed(CardTile.width), spacing: Spacing.s4), count: Self.columns), alignment: .leading, spacing: Spacing.s4) {
						ForEach(model.choices) { choice in
							CardTile(model: model, choice: choice, isSelected: model.selection == choice.id) {
								model.selection = choice.id
								focus = .tiles
							} add: {
								choose(choice, add)
							}
							.id(choice.id)
						}
					}
					.padding(.horizontal, Spacing.s5)
					.padding(.bottom, Spacing.s5)
				}
			}
			.focusable(interactions: .edit)
			.focusEffectDisabled()
			.focused($focus, equals: .tiles)
			.onMoveCommand { move($0) }
			.onKeyPress(.return) { addChosen(); return .handled }
			.onChange(of: model.selection) { _, id in
				if let id, focus == .tiles { scroll.scrollTo(id) }
			}
		}
		.frame(maxHeight: .infinity)
	}

	private var footer: some View {
		HStack(spacing: Spacing.s2) {
			Spacer()
			Button(ReportCardWords.customize) { if let chosen = model.chosen { choose(chosen, customize) } }
				.buttonStyle(.secondary)
				.keyboardShortcut(.return, modifiers: .command)
				.accessibilityIdentifier("cardGallery.customize")
			Button(ReportCardWords.addCard, action: addChosen)
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("cardGallery.add")
		}
		.disabled(model.chosen == nil)
		.padding(.horizontal, Spacing.s5)
		.frame(height: 64)
	}

	private func move(_ direction: MoveCommandDirection) {
		switch direction {
		case .left: model.moveSelection(by: -1)
		case .right: model.moveSelection(by: 1)
		case .up: model.moveSelection(by: -Self.columns)
		case .down: model.moveSelection(by: Self.columns)
		@unknown default: break
		}
	}

	private func addChosen() {
		if let chosen = model.chosen { choose(chosen, add) }
	}

	private func choose(_ choice: CardChoice, _ act: (CardChoice) -> Void) {
		guard !hasChosen else { return }
		hasChosen = true
		dismiss()
		act(choice)
	}
}

private struct GroupRow: View {
	let title: String
	let isSelected: Bool
	let action: () -> Void
	@State private var isHovering = false

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.text(.body, weight: isSelected ? .semibold : .regular))
				.foregroundStyle(isSelected ? .textPrimary : .textSecondary)
				.lineLimit(1)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, Spacing.s3)
				.frame(height: 32)
				.background(isSelected ? Color.surfaceSelected : isHovering ? Color.surfaceHover : .clear, in: .rect(cornerRadius: Radius.control))
				.contentShape(.rect(cornerRadius: Radius.control))
				.motion(.instant, value: isHovering)
		}
		.buttonStyle(.plain)
		.onHover { isHovering = $0 }
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}

private struct CardTile: View {
	static let width: CGFloat = 242
	static let height: CGFloat = 252
	private static let previewHeight: CGFloat = 152

	let model: CardGalleryModel
	let choice: CardChoice
	let isSelected: Bool
	let select: () -> Void
	let add: () -> Void
	@State private var isHovering = false

	private var failure: LoadFailure? {
		if case .failed(let failure) = model.previews[choice.id] { failure } else { nil }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			preview
				.frame(width: Self.width - 2 * Spacing.s2, height: Self.previewHeight, alignment: .topLeading)
				.clipShape(.rect(cornerRadius: Radius.control))
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: Spacing.s0) {
				Text(choice.title)
					.font(.text(.heading, weight: .semibold))
					.lineLimit(1)
					.truncationMode(.tail)
				Text(choice.question)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.lineLimit(2)
					.help(choice.question)
				if model.isPresent(choice) {
					Text(ReportCardWords.alreadyAdded)
						.font(.text(.caption, weight: .medium))
						.foregroundStyle(.textSecondary)
				}
			}
			.padding(.horizontal, Spacing.s1)
			Spacer(minLength: 0)
		}
		.padding(Spacing.s2)
		.frame(width: Self.width, height: Self.height, alignment: .topLeading)
		.background(isSelected ? Color.accentSoft : isHovering ? Color.surfaceHover : Color.surfaceWindow, in: .rect(cornerRadius: Radius.section))
		.overlay {
			RoundedRectangle(cornerRadius: Radius.section)
				.strokeBorder(isSelected ? Color.focusRing : Color.edgeGrouped, lineWidth: isSelected ? 2 : 1)
		}
		.contentShape(.rect(cornerRadius: Radius.section))
		.onTapGesture(count: 2, perform: add)
		.simultaneousGesture(TapGesture().onEnded(select))
		.onHover { isHovering = $0 }
		.help(choice.title)
		.task { await model.draw(choice) }
		.accessibilityElement(children: .ignore)
		.accessibilityLabel([choice.title, choice.question, model.isPresent(choice) ? ReportCardWords.alreadyAdded : nil, failure?.title].compactMap(\.self).joined(separator: ", "))
		.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
		.accessibilityAction(.default, select)
		.accessibilityAction(named: ReportCardWords.addCard, add)
		.accessibilityActions {
			if failure != nil {
				Button(LoadWords.tryAgain) { Task { await model.retry(choice) } }
			}
		}
		.accessibilityIdentifier("cardGallery.card.\(choice.id)")
	}

	@ViewBuilder private var preview: some View {
		switch model.previews[choice.id] {
		case .drawn(let card):
			DashboardCardFace(card: card.drawn(at: choice.kind.minimumSize), format: model.format, showsTitle: false)
				.background(.surfaceGrouped)
				.allowsHitTesting(false)
				.motionTransition(.fade)
		case .failed(let failure):
			LoadFailureView(failure: failure, place: .card, identifier: "cardGallery.failure") { await model.retry(choice) }
				.background(.surfaceGrouped)
		case nil:
			Color.surfaceGrouped
		}
	}
}
