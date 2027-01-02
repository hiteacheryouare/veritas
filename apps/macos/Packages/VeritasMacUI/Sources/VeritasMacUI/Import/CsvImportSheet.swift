import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// File, "Import Transactions…" with a CSV, and "Import from Another App…":
/// one sheet that walks the file through the mapper, the account and category
/// steps, the review and the transfer pairs. Nothing is written until Import.
struct CsvImportSheet: View {
	@Bindable var model: CsvImportModel
	@State private var press = OpeningPress()
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog(title, onClose: leave) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				subtitle
				content
			}
		} footer: {
			footer
		}
		.task { await model.load() }
		.onChange(of: model.step) { press.shownAgain() }
		.onChange(of: model.isFinished) { _, finished in
			if finished { dismiss() }
		}
		.tracksUnsavedEdits(unsavedDraft, isReady: model.mapping != nil)
		.containerIdentifier("sheet.csvImport")
	}

	private var unsavedDraft: [AnyHashable] {
		[
			model.mapping, model.accountDrafts.map { [$0.pick, $0.name, $0.kind] as [AnyHashable] },
			model.categoryDrafts.map { [$0.key, $0.value.pick, $0.value.name, $0.value.group, $0.value.newGroupName] as [AnyHashable] }.sorted { "\($0)" < "\($1)" },
			model.picked, model.bills, model.selectedPairs, model.tagExcluded, model.markCleared, model.remember, model.mappingName, model.saveChoice,
		]
	}

	private var title: String {
		switch model.step {
		case .mapper: "Which column is which?"
		case .accounts: CsvWords.accountsHeading
		case .categories: CsvWords.categoriesHeading
		case .review: CsvWords.reviewHeading
		case .pairs: CsvWords.pairsHeading
		}
	}

	@ViewBuilder private var subtitle: some View {
		if let account = model.targetAccountName {
			Text(CsvWords.intoAccount(file: model.fileName, account: account)).foregroundStyle(.textSecondary)
		} else {
			Text(model.fileName).foregroundStyle(.textSecondary)
		}
	}

	@ViewBuilder private var content: some View {
		if let problem = model.problem {
			ProblemNote(text: problem)
				.accessibilityIdentifier("csv.problem")
				.revealsInDialog("csv.problem")
		}
		switch model.step {
		case .mapper: CsvMapperStep(model: model)
		case .accounts: CsvAccountsStep(model: model)
		case .categories: CsvCategoriesStep(model: model)
		case .review: CsvReviewStep(model: model)
		case .pairs: CsvPairsStep(model: model)
		}
		if model.isLoading && model.preview == nil && model.mapper == nil {
			ScreenState(kind: .loading).frame(height: 240)
		}
	}

	/// Every step has its own default button in the same place, so the press that brought a step up mustn't answer it too.
	private func unlessArriving(_ action: @escaping @MainActor () async -> Void) {
		guard !press.isStillArriving() else { return }
		Task { await action() }
	}

	private func importReviewed() async {
		guard await !model.apply() else { return }
		press.shownAgain()
		if let problem = model.problem { AccessibilityNotification.Announcement(problem).post() }
	}

	/// Cancel stops an import on its way, and the sheet stays.
	private func leave() {
		if model.isApplying { model.stopApplying() } else { dismiss() }
	}

	@ViewBuilder private var footer: some View {
		Group {
			if model.step == .review {
				Text(CsvWords.summary(added: model.added, linked: model.linked, toImported: model.linkedToImported))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("csv.summary")
				ImportProgress(isApplying: model.isApplying, meter: model.meter)
			}
			Spacer()
			switch model.step {
			case .mapper:
				Button(CsvWords.cancelButton, action: leave)
					.buttonStyle(.secondary)
					.accessibilityIdentifier("csv.cancel")
				Button(CsvWords.continueButton) { unlessArriving { await model.continueFromMapper() } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canContinueFromMapper)
					.accessibilityIdentifier("csv.continue")
			case .accounts, .categories:
				Button(CsvWords.cancelButton, action: leave)
					.buttonStyle(.secondary)
					.accessibilityIdentifier("csv.cancel")
				Button(CsvWords.backButton) { model.back() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("csv.back")
				Button(CsvWords.continueButton) { unlessArriving { model.next() } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canGoNext)
					.accessibilityIdentifier("csv.next")
			case .review:
				Button(CsvWords.backButton) { model.back() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("csv.back")
				Button(CsvWords.cancelButton, action: leave)
					.buttonStyle(.secondary)
					.accessibilityIdentifier("csv.cancel")
				Button(CsvWords.importButton(adding: model.added)) { unlessArriving(importReviewed) }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canApply)
					.accessibilityIdentifier("csv.apply")
			case .pairs:
				Button(CsvWords.leaveAsTheyAre) { model.finish() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("csv.pairs.leave")
				Button(CsvWords.makeSelected) { unlessArriving { await model.makeSelectedTransfers() } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canMakeTransfers)
					.accessibilityIdentifier("csv.pairs.make")
			}
		}
	}
}
