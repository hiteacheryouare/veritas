import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Card details (design/layouts.md §22): the whole face, then what's known about it. For a card
/// that has no register of its own.
struct CardDetailsSheet: View {
	/// What the dialog can open in its place.
	struct Actions {
		let edit: (WalletCard) -> Void
		let changeDesign: (WalletCard) -> Void
		let reload: (WalletCard) -> Void
	}

	@State private var model: CardDetailsModel
	@State private var lamp = CardLamp()
	let actions: Actions
	@Environment(\.dismissTakeover) private var dismiss

	init(model: CardDetailsModel, actions: Actions) {
		_model = State(initialValue: model)
		self.actions = actions
	}

	private var workspace: WorkspaceModel { model.workspace }
	private var isReadOnly: Bool { workspace.readOnly != nil }
	private var isCounted: Bool { model.card.account == nil }
	private var secrets: [(field: CardDetailField, title: String)] {
		[(.number, WalletWords.number), (.pin, WalletWords.pin)].filter { workspace.cardSecrets.has($0.0, on: model.card.id) }
	}

	var body: some View {
		let card = model.card
		TakeoverDialog(card.name) {
			VStack(spacing: Spacing.s4) {
				LampCard(
					art: CardArt(card, in: workspace.cards), strip: .shown(model.words.strip), spoken: model.words.spoken, lamp: lamp,
					changeDesign: isReadOnly ? nil : { actions.changeDesign(card) }
				)
				if !secrets.isEmpty || !model.rows.isEmpty { rows }
			}
		} footer: {
			Button(WalletWords.editCard) { actions.edit(card) }
				.buttonStyle(.secondary)
				.disabled(isReadOnly)
				.accessibilityIdentifier("cardDetails.edit")
			if isCounted {
				Button(WalletWords.reload) { actions.reload(card) }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(isReadOnly)
					.accessibilityIdentifier("cardDetails.reload")
			} else {
				Button(WalletFormWords.done) { dismiss() }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.accessibilityIdentifier("cardDetails.done")
			}
		}
		.task(id: workspace.changeCount) { await model.load() }
		.onDisappear { workspace.cardSecrets.hide(cardID: card.id) }
		.containerIdentifier("sheet.cardDetails")
	}

	private var rows: some View {
		GroupedRows {
			ForEach(Array(secrets.enumerated()), id: \.element.field) { index, secret in
				if index > 0 { Divider() }
				PrivateRow(title: secret.title, field: secret.field, cardID: model.card.id, workspace: workspace)
					.padding(.horizontal, Spacing.s4)
			}
			ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
				if index > 0 || !secrets.isEmpty { Divider() }
				LabeledRow(row.label) { value(row) }
			}
		}
	}

	@ViewBuilder private func value(_ row: CardDetailsModel.Row) -> some View {
		if let opens = row.opens {
			Button(row.value) {
				dismiss()
				switch opens {
				case .envelope(let id): workspace.openEnvelope(id)
				case .account(let id): workspace.go(to: .account(id: id), arrival: .drill)
				}
			}
			.buttonStyle(.accentLink)
			.lineLimit(1)
			.accessibilityIdentifier("cardDetails.\(row.id)")
		} else {
			CardFact(value: row.value, warns: row.warns)
				.accessibilityElement(children: .combine)
				.accessibilityLabel(row.spoken ?? row.value)
				.accessibilityIdentifier("cardDetails.\(row.id)")
		}
	}
}

/// A card's fact on a row. A date about to pass, or passed, has the clock it has on the face.
struct CardFact: View {
	let value: String
	var warns = false

	var body: some View {
		HStack(spacing: Spacing.s1) {
			if warns { Image(systemName: "clock").imageScale(.small).accessibilityHidden(true) }
			Text(value).lineLimit(1)
		}
		.foregroundStyle(warns ? Color.tone(.warning, .ink) : .textPrimary)
	}
}

/// The cards on a credit or bank account, at the end of its register's summary.
struct AccountCards: View {
	static let shown = 2
	let cards: [WalletCard]
	let shelf: CardShelf
	let accountName: String?
	let open: (WalletCard) -> Void
	let openWallet: () -> Void

	/// The register is already titled with the one card's name when that's what the account is called.
	private var showsNames: Bool { cards.count > 1 || cards.first?.name != accountName }

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.s3) {
			ForEach(cards.prefix(Self.shown)) { card in
				Button { open(card) } label: {
					VStack(alignment: .leading, spacing: Spacing.s0) {
						// Both ways, so a short window takes its height from the rows and never from the picture.
						CardFace(CardArt(card, in: shelf), strip: .art)
							.frame(width: Size.cardSmall, height: Size.cardSmall / CardFace.shape)
							.reportsFrame("register.card.\(card.id).face")
							.padding(.bottom, Spacing.s1)
						if showsNames { Text(card.name).foregroundStyle(.textPrimary) }
						if let digits = card.print.lastFour { Text(WalletWords.lastFour(digits)).foregroundStyle(.textSecondary) }
					}
					.font(.text(.caption))
					.lineLimit(1)
					.frame(width: Size.cardSmall, alignment: .leading)
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.help(card.name)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel([card.name, card.print.lastFour.map(WalletWords.spokenLastFour)].compactMap(\.self).joined(separator: ", "))
				.accessibilityAddTraits(.isButton)
				.accessibilityAction { open(card) }
				.accessibilityIdentifier("register.card.\(card.id)")
			}
			if cards.count > Self.shown {
				Button(WalletWords.moreCards(cards.count - Self.shown), action: openWallet)
					.buttonStyle(.ghost)
					.controlSize(.small)
					.frame(height: Size.cardSmall / CardFace.shape)
					.accessibilityIdentifier("register.moreCards")
			}
		}
	}
}
