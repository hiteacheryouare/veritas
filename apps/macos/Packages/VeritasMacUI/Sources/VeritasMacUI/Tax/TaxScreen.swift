import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The Tax summary (R-REP-8, docs/finance/tax-buckets.md), in the Net Profit
/// table's style: each bucket's total opens into its rows, and the rows whose
/// tags name more than one bucket sit under "Needs a decision".
struct TaxScreen: View {
	let workspace: WorkspaceModel
	@State private var model: TaxSummaryModel
	@FocusState private var hasKeyFocus: Bool
	@State private var setup: TaxSetupModel?

	init(workspace: WorkspaceModel, model: TaxSummaryModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? TaxSummaryModel(workspace: workspace))
	}

	var body: some View {
		PageScaffold(explainer: hasRows ? TaxSetupWords.explainer : nil) {
			EmptyView()
		} sections: {
			if model.hasLoaded {
				if !model.conflicts.isEmpty { undecided }
				if !model.buckets.isEmpty { buckets }
			}
		}
		.dimsWhileReloading(model.isLoading && model.hasLoaded)
		.loads(!model.hasLoaded, failure: model.failure, in: workspace) { await model.load() }
		.overlay {
			if model.hasLoaded, model.failure == nil, !hasRows {
				EmptyState("Nothing in a tax bucket in \(String(model.year))", symbol: "doc.text.magnifyingglass", message: TaxSetupWords.emptyMessage) {
					chooseButton
						.buttonStyle(.primary)
						.accessibilityIdentifier("tax.empty.chooseEnvelopes")
				}
				.containerIdentifier("tax.empty")
			}
		}
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.pageSwallowsArrows()
		.focusedSceneValue(\.budgetMonths, BudgetMonthActions(
			canGoBack: true,
			canGoForward: model.canGoForward,
			previous: { Task { await model.previous() } },
			next: { Task { await model.next() } }
		))
		.toolbar {
			ToolbarItemGroup(placement: .navigation) {
				PeriodStepper(canGoForward: model.canGoForward, previous: { Task { await model.previous() } }, next: { Task { await model.next() } }, id: "tax") {
					Picker("Year", selection: Binding(get: { model.year }, set: { year in Task { await model.choose(year) } })) {
						ForEach(model.years, id: \.self) { Text(String($0)).tag($0) }
					}
					.pickerStyle(.menu)
					.labelsHidden()
					.fixedSize()
					.accessibilityIdentifier("tax.yearPicker")
				}
			}
			ToolbarItem(placement: .primaryAction) {
				Menu {
					Button("PDF…") { Task { await TaxExportPanel.runPDF(for: model, workspace: workspace) } }
						.disabled(model.document == nil)
						.accessibilityIdentifier("tax.export.pdf")
					Divider()
					Button("Summary CSV…") { Task { await TaxExportPanel.run(.summary, for: model) } }
						.accessibilityIdentifier("tax.export.summary")
					Button("Detail CSV…") { Task { await TaxExportPanel.run(.detail, for: model) } }
						.accessibilityIdentifier("tax.export.detail")
				} label: {
					Label("Export", systemImage: "square.and.arrow.up")
				}
				.labelStyle(.titleAndIcon)
				.menuStyle(.button)
				.buttonStyle(.primary)
				.disabled(!model.hasLoaded || model.failure != nil)
				.accessibilityIdentifier("tax.export")
			}
			.sharedBackgroundVisibility(.hidden)
			.visibilityPriority(.high)
		}
		.task(id: workspace.changeCount) { await model.load() }
		.takeover(item: $setup, size: .medium) { setup in
			TaxSetupSheet(model: setup)
		}
		.containerIdentifier("screen.tax")
	}

	private var hasRows: Bool { !model.buckets.isEmpty || !model.conflicts.isEmpty }

	private var undecided: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionHeader(TaxSetupWords.undecided, subtitle: TaxSetupWords.undecidedNote) {
				if model.buckets.isEmpty { chooser }
			}
			.padding(.leading, Spacing.s1)
			VStack(spacing: 0) {
				ForEach(Array(model.conflicts.enumerated()), id: \.element.transactionId) { index, row in
					if index > 0 { Divider().overlay(Color.tone(.warning, .edge)) }
					TaxDetailLine(row: row, amount: row.amount, format: model.format, indent: Spacing.s4)
				}
			}
			.padding(.vertical, Spacing.s1)
			.cardSurface(tone: .warning)
			.containerIdentifier("tax.conflicts")
		}
	}

	private var buckets: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
				SectionTitle(TaxSetupWords.buckets(model.year)).fixedSize()
				WhatsThis(TaxSetupWords.bucket, TaxSetupWords.bucketHelp)
				Spacer(minLength: Spacing.s3)
				chooser
			}
			TaxBucketTable(model: model)
			waiting
			details
		}
	}

	@ViewBuilder private var waiting: some View {
		if let line = model.waitingLine {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				Text(line.text)
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
				Button(line.link) { model.showWaiting() }
					.buttonStyle(.accentLink)
					.fixedSize()
					.accessibilityIdentifier("tax.waiting.show")
			}
			.font(.text(.body))
			.padding(.horizontal, Spacing.s4)
			.containerIdentifier("tax.waiting")
		}
	}

	@ViewBuilder private var details: some View {
		if model.hasDetails, let summary = model.summary {
			Details(.tax, identifier: "tax.details") {
				Grid(alignment: .leading, horizontalSpacing: Spacing.s5, verticalSpacing: Spacing.s2) {
					if !summary.offBudgetInterest.isEmpty {
						Text(InterestWords.offBudgetInterest)
							.foregroundStyle(.textSecondary)
							.accessibilityAddTraits(.isHeader)
						ForEach(summary.offBudgetInterest, id: \.accountId) { earned in
							GridRow {
								Text(earned.accountName)
								Text(model.format.amount(earned.total))
									.font(.figures(.body))
									.gridColumnAlignment(.trailing)
							}
							.accessibilityElement(children: .combine)
						}
						if let estimated = model.words.estimatedOffBudget(summary.offBudgetEstimated) {
							Text(estimated)
								.foregroundStyle(.textSecondary)
								.fixedSize(horizontal: false, vertical: true)
								.accessibilityIdentifier("tax.details.estimated")
						}
					}
					if summary.paidAddedInterest {
						GridRow {
							Text(InterestWords.paidOnLoans).foregroundStyle(.textSecondary)
							Text(InterestWords.lendersStatement)
						}
						.accessibilityElement(children: .combine)
					}
				}
				.font(.text(.body))
				.padding(.horizontal, Spacing.s2)
			}
		}
	}

	private var chooser: some View {
		chooseButton
			.buttonStyle(.ghost)
			.accessibilityIdentifier("tax.chooseEnvelopes")
	}

	private var chooseButton: some View {
		Button(TaxSetupWords.button) { setup = TaxSetupModel(workspace: workspace) }
			.disabled(workspace.readOnly != nil)
	}
}

private struct TaxBucketTable: View {
	let model: TaxSummaryModel

	var body: some View {
		GroupedRows {
			ForEach(Array(model.buckets.enumerated()), id: \.element.bucket) { index, total in
				if index > 0 { Divider().overlay(Color.separator) }
				BucketRow(total: total, isExpanded: model.expanded.contains(total.bucket), format: model.format) {
					model.toggle(total.bucket)
				}
				if model.expanded.contains(total.bucket) {
					ForEach(model.rows(in: total.bucket), id: \.transactionId) { row in
						Divider().overlay(Color.separator).padding(.leading, 44)
						TaxDetailLine(row: row, amount: row.counted ?? row.amount, format: model.format, indent: 44)
					}
				}
			}
		}
		.containerIdentifier("tax.buckets")
	}
}

private struct BucketRow: View {
	let total: TaxBucketTotal
	let isExpanded: Bool
	let format: MoneyFormat
	let toggle: () -> Void

	/// TAX-4: a negative total stays negative, with a neutral note under it.
	private var notes: [String] { TaxBuckets.notes(for: total, format: format) }

	var body: some View {
		let name = TaxBuckets.name(total.bucket)
		Button(action: toggle) {
			VStack(alignment: .trailing, spacing: Spacing.s0) {
				HStack(spacing: Spacing.s1) {
					Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
						.font(.text(.caption, weight: .semibold))
						.foregroundStyle(.textTertiary)
						.frame(width: 12)
					Text(name)
						.font(.text(.body, weight: .medium))
						.foregroundStyle(.textPrimary)
						.lineLimit(1)
					Spacer(minLength: Spacing.s4)
					ReportAmount(amount: total.total, format: format, weight: .semibold)
				}
				ForEach(notes, id: \.self) { note in
					Text(note)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.multilineTextAlignment(.trailing)
				}
			}
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, notes.isEmpty ? 0 : Spacing.s2)
			.frame(minHeight: 38)
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.help(ReportWords.showTransactions(total.count) ?? "")
		.accessibilityLabel((["\(name), \(format.amount(total.total))"] + notes).joined(separator: ". "))
		.accessibilityHint(ReportWords.showTransactions(total.count) ?? "")
		.accessibilityValue(isExpanded ? "expanded" : "collapsed")
		.accessibilityIdentifier("tax.bucket.\(TaxBuckets.id(total.bucket))")
	}
}

/// One of the core's detail rows: date, category, and an amount.
private struct TaxDetailLine: View {
	let row: TaxDetailRow
	let amount: Int64
	let format: MoneyFormat
	let indent: CGFloat

	var body: some View {
		HStack(spacing: Spacing.s3) {
			Text(Self.date(row.date))
				.font(.figures(.body, weight: .regular))
				.foregroundStyle(.textSecondary)
				.frame(width: 56, alignment: .leading)
			Text(row.category ?? EnvelopeWords.uncategorized)
				.foregroundStyle(.textSecondary)
				.lineLimit(1)
			if row.fromTag {
				Image(systemName: "number")
					.imageScale(.small)
					.foregroundStyle(.textTertiary)
					.help("Tagged")
					.accessibilityLabel("Tagged")
			}
			Spacer(minLength: Spacing.s4)
			ReportAmount(amount: amount, format: format, weight: .regular)
		}
		.font(.text(.body))
		.padding(.leading, indent)
		.padding(.trailing, Spacing.s4)
		.frame(minHeight: 32)
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("tax.row.\(row.transactionId)")
	}

	/// "Mar 14": the year is the screen's.
	static func date(_ text: String) -> String {
		DatePreferences.text(civil: text, withYear: false)
	}
}
