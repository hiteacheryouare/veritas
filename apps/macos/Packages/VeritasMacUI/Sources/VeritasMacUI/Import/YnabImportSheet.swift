import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// File, "Import from YNAB…": one sheet that walks a YNAB export through the
/// basics, the account types, the categories and the review. Nothing is written
/// until Create budget, and the result is always a new budget.
struct YnabImportSheet: View {
	@Bindable var model: YnabImportModel
	@State private var press = OpeningPress()

	var body: some View {
		TakeoverDialog(title, onClose: { model.cancel() }) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				Text(model.fileNames.joined(separator: ", ")).foregroundStyle(.textSecondary)
				content
			}
		} footer: {
			footer
		}
		.task { await model.load() }
		.onChange(of: model.step) { press.shownAgain() }
		.tracksUnsavedEdits(unsavedDraft, isReady: !model.currencies.isEmpty)
		.containerIdentifier("sheet.ynabImport")
	}

	private var unsavedDraft: [AnyHashable] {
		[
			model.name, model.currencyCode, model.numberStyle, model.dateOrder, model.confirmCurrency, model.accountKinds, model.income,
			model.paymentChoices, model.hidden, model.incomeGroupName, model.incomeCategoryName,
		]
	}

	private var title: String {
		switch model.step {
		case .basics: YnabWords.basicsHeading
		case .accounts: YnabWords.accountsHeading
		case .categories: YnabWords.categoriesHeading
		case .review: YnabWords.reviewHeading
		}
	}

	@ViewBuilder private var content: some View {
		if let problem = model.problem {
			ProblemNote(text: problem).accessibilityIdentifier("ynab.problem")
		}
		switch model.step {
		case .basics: YnabBasicsStep(model: model)
		case .accounts: YnabAccountsStep(model: model)
		case .categories: YnabCategoriesStep(model: model)
		case .review: YnabReviewStep(model: model)
		}
		if model.isLoading && model.preview == nil {
			ScreenState(kind: .loading).frame(height: 240)
		}
	}

	@ViewBuilder private var footer: some View {
		Group {
			if model.isStale || model.isLoading {
				ProgressView().controlSize(.small)
					.accessibilityIdentifier("ynab.updating")
			}
			Spacer()
			Button(YnabWords.cancelButton) { model.cancel() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("ynab.cancel")
			if model.step != .basics {
				Button(YnabWords.backButton) { model.back() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("ynab.back")
			}
			if model.step == .review {
				Button(YnabWords.importButton) {
					guard !press.isStillArriving() else { return }
					Task { await model.create() }
				}
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canCreate)
					.accessibilityIdentifier("ynab.create")
			} else {
				Button(YnabWords.continueButton) {
					guard !press.isStillArriving() else { return }
					model.next()
				}
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canContinue)
					.accessibilityIdentifier("ynab.continue")
			}
		}
	}
}

private struct YnabBasicsStep: View {
	@Bindable var model: YnabImportModel
	@State private var showsMore = false
	@FocusState private var isNameFocused: Bool

	private var asksNumberFormat: Bool {
		model.blockers.contains { if case .decimalMark = $0 { true } else { false } }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			GroupedRows {
				LabeledRow(YnabWords.nameLabel) {
					TextField(YnabWords.nameLabel, text: $model.name)
						.veritasField()
						.labelsHidden()
						.frame(width: 260)
						.focused($isNameFocused)
						.accessibilityIdentifier("ynab.name")
				}
				Divider().padding(.leading, Spacing.s4)
				LabeledRow(YnabWords.currencyLabel) {
					Picker(YnabWords.currencyLabel, selection: Binding(get: { model.currencyCode }, set: model.choose(currency:))) {
						if model.currencyCode.isEmpty { Text(YnabWords.chooseCurrency).tag("") }
						ForEach(model.currencies) { currency in
							Text("\(currency.name) (\(currency.code))").tag(currency.code)
						}
					}
					.labelsHidden()
					.fixedSize()
					.disabled(model.currencies.isEmpty)
					.accessibilityIdentifier("ynab.currency")
				}
			}
			MoreOptions(identifier: "ynab.more", isExpanded: Binding(get: { showsMore || asksNumberFormat }, set: { showsMore = $0 })) {
				GroupedRows {
					LabeledRow(YnabWords.numberFormatLabel) {
						Picker(YnabWords.numberFormatLabel, selection: Binding(get: { model.numberStyle }, set: model.choose(numberStyle:))) {
							ForEach(NumberStyle.allCases, id: \.self) { style in
								Text(style.sample).tag(style)
							}
						}
						.labelsHidden()
						.fixedSize()
						.font(.figures(.body))
						.accessibilityIdentifier("ynab.numberFormat")
					}
				}
			}
			ForEach(Array(model.blockers.enumerated()), id: \.offset) { _, blocker in
				blockerView(blocker)
			}
			if model.blockers.contains(.nothingReadable) {
				YnabRefusedRows(model: model)
			}
		}
		.focusOnAppear($isNameFocused)
	}

	@ViewBuilder private func blockerView(_ blocker: YnabBlocker) -> some View {
		switch blocker {
		case .dateOrder:
			dateOrder
		case .currency(_, let budget, _):
			VStack(alignment: .leading, spacing: Spacing.s2) {
				if let text = YnabWords.blocker(blocker) { Text(text) }
				Button("Use \(budget) Anyway") { model.confirmDifferentCurrency() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("ynab.confirmCurrency")
			}
			.accessibilityIdentifier("ynab.blocker.currency")
		case .decimalMark, .nothingReadable:
			if let text = YnabWords.blocker(blocker) {
				Text(text).accessibilityIdentifier("ynab.blocker")
			}
		case .accountTypes, .income, .names:
			EmptyView()
		}
	}

	@ViewBuilder private var dateOrder: some View {
		if let preview = model.preview {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				switch preview.dateProof {
				case .ambiguous(let formats):
					Text(YnabWords.useDateOrder).font(.text(.body, weight: .semibold))
					ForEach(preview.dateSamples, id: \.text) { sample in
						Text("\(sample.text) is \(sample.readings.map(\.date).joined(separator: " or "))")
							.font(.text(.caption)).foregroundStyle(.textSecondary)
					}
					Picker(YnabWords.useDateOrder, selection: Binding(get: { model.dateOrder }, set: { if let order = $0 { model.choose(dateOrder: order) } })) {
						Text(YnabWords.chooseDateOrder).tag(CsvDateFormat?.none)
						ForEach(formats, id: \.self) { format in
							Text(CsvWords.title(format)).tag(Optional(format))
						}
					}
					.labelsHidden()
					.frame(width: 320)
					.accessibilityIdentifier("ynab.dateOrder")
				case .noneFit, .proven:
					Text(YnabWords.noDateFits)
				}
			}
			.accessibilityIdentifier("ynab.blocker.dateOrder")
		}
	}
}
