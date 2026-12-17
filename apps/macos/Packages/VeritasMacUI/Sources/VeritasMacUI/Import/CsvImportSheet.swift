import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// File, "Import Transactions…" with a CSV, and "Import from Another App…":
/// one sheet that walks the file through the mapper, the account and category
/// steps, the review and the transfer pairs. Nothing is written until Import.
struct CsvImportSheet: View {
	@Bindable var model: CsvImportModel
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s4) {
			header
			ScrollView {
				VStack(alignment: .leading, spacing: Spacing.s4) {
					content
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(height: 440)
			footer
		}
		.padding(Spacing.s5)
		.frame(width: 720)
		.task { await model.load() }
		.onChange(of: model.isFinished) { _, finished in
			if finished { dismiss() }
		}
		.containerIdentifier("sheet.csvImport")
	}

	private var title: String {
		switch model.step {
		case .mapper: "Match the columns"
		case .accounts: CsvWords.accountsHeading
		case .categories: CsvWords.categoriesHeading
		case .review: CsvWords.reviewHeading
		case .pairs: CsvWords.pairsHeading
		}
	}

	private var header: some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text(title).font(.text(.title, weight: .semibold))
				.accessibilityIdentifier("csv.title")
			if let account = model.targetAccountName {
				Text(CsvWords.intoAccount(file: model.fileName, account: account)).foregroundStyle(.textSecondary)
			} else {
				Text(model.fileName).foregroundStyle(.textSecondary)
			}
		}
	}

	@ViewBuilder private var content: some View {
		if let problem = model.problem {
			ProblemNote(text: problem).accessibilityIdentifier("csv.problem")
		}
		switch model.step {
		case .mapper: CsvMapperStep(model: model)
		case .accounts: CsvAccountsStep(model: model)
		case .categories: CsvCategoriesStep(model: model)
		case .review: CsvReviewStep(model: model)
		case .pairs: CsvPairsStep(model: model)
		}
		if model.isLoading && model.preview == nil && model.mapper == nil {
			ProgressView().frame(maxWidth: .infinity)
		}
	}

	private var footer: some View {
		HStack {
			if model.step == .review {
				Text(CsvWords.summary(added: model.added, linked: model.linked))
					.foregroundStyle(.textSecondary)
					.accessibilityIdentifier("csv.summary")
			}
			Spacer()
			switch model.step {
			case .mapper:
				Button(CsvWords.cancelButton) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("csv.cancel")
				Button(CsvWords.continueButton) { Task { await model.continueFromMapper() } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canContinueFromMapper)
					.accessibilityIdentifier("csv.continue")
			case .accounts, .categories:
				Button(CsvWords.cancelButton) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("csv.cancel")
				Button(CsvWords.backButton) { model.back() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("csv.back")
				Button(CsvWords.continueButton) { model.next() }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canGoNext)
					.accessibilityIdentifier("csv.next")
			case .review:
				Button(CsvWords.backButton) { model.back() }
					.buttonStyle(.secondary)
					.accessibilityIdentifier("csv.back")
				Button(CsvWords.cancelButton) { dismiss() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("csv.cancel")
				Button(CsvWords.importButton(adding: model.added)) { Task { await model.apply() } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canApply)
					.accessibilityIdentifier("csv.apply")
			case .pairs:
				Button(CsvWords.leaveAsTheyAre) { model.finish() }
					.buttonStyle(.secondary)
					.keyboardShortcut(.cancelAction)
					.accessibilityIdentifier("csv.pairs.leave")
				Button(CsvWords.makeSelected) { Task { await model.makeSelectedTransfers() } }
					.buttonStyle(.primary)
					.keyboardShortcut(.defaultAction)
					.disabled(!model.canMakeTransfers)
					.accessibilityIdentifier("csv.pairs.make")
			}
		}
	}
}
