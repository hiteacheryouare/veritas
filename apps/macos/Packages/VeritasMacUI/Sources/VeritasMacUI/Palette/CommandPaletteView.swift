import SwiftUI
import VeritasDesign
import VeritasKit

/// ⌘K. Type to narrow, ↑ and ↓ to pick, Return to go, Esc to close. A glass
/// shell floating over the window with no scrim; the field and the list sit on
/// solid `surface-raised` inside it.
struct CommandPaletteView: View {
	let index: PaletteIndex
	let format: MoneyFormat
	let choose: (PaletteItem) -> Void
	let close: () -> Void
	@State private var query = ""
	@State private var highlighted: PaletteItem.ID?
	@FocusState private var isFieldFocused: Bool

	private var results: [PaletteItem] {
		index.results(for: query)
	}

	var body: some View {
		VStack(spacing: 0) {
			field
			Divider()
			PaletteResults(results: results, format: format, highlighted: $highlighted, activate: choose)
		}
		.frame(width: Size.palette)
		.background(.surfaceRaised)
		.glassEffect(.regular, in: .rect(cornerRadius: Radius.dialog))
		.clipShape(.rect(cornerRadius: Radius.dialog))
		.onAppear {
			highlighted = results.first?.id
			// Set at once, SwiftUI leaves first responder with the sidebar or the page behind; a turn later it moves.
			isFieldFocused = false
			Task { @MainActor in isFieldFocused = true }
		}
		.background {
			Button("Close", action: close)
				.keyboardShortcut(.cancelAction)
				.opacity(0)
				.accessibilityHidden(true)
		}
		.onChange(of: query) { highlighted = results.first?.id }
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("palette")
	}

	private var field: some View {
		HStack(spacing: Spacing.s2) {
			Image(systemName: "magnifyingglass")
				.foregroundStyle(.textTertiary)
				.accessibilityHidden(true)
			TextField("Go to anything", text: $query)
				.textFieldStyle(.plain)
				.font(.text(.heading))
				.focused($isFieldFocused)
				.onSubmit { results.first { $0.id == highlighted }.map(choose) }
				.onKeyPress(.downArrow) { move(by: 1) }
				.onKeyPress(.upArrow) { move(by: -1) }
				.onKeyPress(.escape) {
					close()
					return .handled
				}
				.accessibilityIdentifier("palette.field")
		}
		.padding(.horizontal, Spacing.s4)
		.frame(height: 48)
	}

	private func move(by step: Int) -> KeyPress.Result {
		let ids = results.map(\.id)
		guard !ids.isEmpty else { return .handled }
		let index = highlighted.flatMap { ids.firstIndex(of: $0) } ?? -step
		highlighted = ids[min(max(index + step, 0), ids.count - 1)]
		return .handled
	}
}

struct PaletteResults: View {
	static let row: CGFloat = 32
	static let tallest: CGFloat = 340

	/// The list hugs its rows, up to `tallest`, where it scrolls.
	static func height(rows: Int) -> CGFloat {
		min(CGFloat(rows) * row + 2 * Spacing.s2, tallest)
	}

	let results: [PaletteItem]
	let format: MoneyFormat
	@Binding var highlighted: PaletteItem.ID?
	let activate: (PaletteItem) -> Void

	var body: some View {
		if results.isEmpty {
			Text("No matches")
				.foregroundStyle(.textSecondary)
				.frame(maxWidth: .infinity, minHeight: 44)
		} else {
			ScrollViewReader { proxy in
				ScrollView {
					LazyVStack(spacing: 0) {
						ForEach(results) { item in
							PaletteRow(item: item, isHighlighted: item.id == highlighted)
								.id(item.id)
								.onTapGesture { activate(item) }
								.onHover { if $0 { highlighted = item.id } }
						}
					}
					.padding(Spacing.s2)
				}
				.frame(height: Self.height(rows: results.count))
				.onChange(of: highlighted) { _, id in
					if let id { proxy.scrollTo(id) }
				}
			}
		}
	}
}

private struct PaletteRow: View {
	let item: PaletteItem
	let isHighlighted: Bool

	var body: some View {
		HStack(spacing: Spacing.s2) {
			if let symbol {
				Image(systemName: symbol)
					.foregroundStyle(.accent)
					.frame(width: 18)
					.accessibilityHidden(true)
			}
			Text(item.title)
				.foregroundStyle(.textPrimary)
			Spacer(minLength: Spacing.s4)
			if let detail = item.detail {
				Text(detail)
					.font(isAccount ? .figures(.body) : .text(.caption))
					.foregroundStyle(isAccount ? .textSecondary : .textTertiary)
			}
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s2)
		.frame(height: PaletteResults.row)
		.background(isHighlighted ? AnyShapeStyle(.accentSoft) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Radius.control))
		.selectionOutline(isHighlighted, cornerRadius: Radius.control)
		.contentShape(.rect)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
		.accessibilityIdentifier("palette.row.\(item.title)")
	}

	private var isAccount: Bool {
		if case .go(.account) = item.target { return true }
		return false
	}

	private var symbol: String? {
		switch item.target {
		case .go(.screen(let screen)): screen.symbol
		case .go(.account) where item.isCard: Screen.wallet.symbol
		case .go(.account), .go(.combined): Screen.accounts.symbol
		case .card, .cardAction, .perform(.addCard): Screen.wallet.symbol
		case .go(.goal): Screen.goals.symbol
		case .go(.report): Screen.reports.symbol
		case .perform(.addTransaction): "plus"
		case .perform(.moveMoney): "arrow.left.arrow.right"
		case .perform(.newBill), .perform(.newPaycheck): "calendar.badge.plus"
		case .perform(.newScheduledTransaction): Screen.automations.symbol
		case .perform(.manageTags): "tag"
		case .perform(.connectAIApp): "app.connected.to.app.below.fill"
		case .perform(.copySnapshot): "doc.on.doc"
		case .perform(.pasteAIReply): "doc.on.clipboard"
		case .perform(.reviewSuggestions): "tray"
		case .perform(.newBudget): "plus.rectangle.on.folder"
		case .perform(.openBudget): "folder"
		case .perform(.importActual), .perform(.importYnab), .perform(.importBankFile), .perform(.importAppCsv): "square.and.arrow.down"
		case .perform(.csvMappings): "tablecells"
		case .perform(.renameBudget): "pencil"
		case .perform(.watchFolder): "eye"
		case .perform(.checkBudget): "checkmark.shield"
		case .perform(.upgrade): "sparkles"
		case .perform(.closeBudget): "xmark.circle"
		}
	}
}
