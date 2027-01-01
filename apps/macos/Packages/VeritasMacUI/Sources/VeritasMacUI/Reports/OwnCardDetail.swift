import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One of Veritas's cards as a full report: every part broken down, and every
/// line the card had no room for (design/layouts.md §17).
struct OwnCardDetail: View {
	@State private var model: CardReportModel
	let workspace: WorkspaceModel
	let desk: CardDesk
	/// Opens the page's Where your money went, when it has one (RC-7.2).
	let openMoneyWent: (() -> Void)?

	init(card: DashboardCard, workspace: WorkspaceModel, desk: CardDesk, openMoneyWent: (() -> Void)? = nil) {
		self.openMoneyWent = openMoneyWent
		self.workspace = workspace
		self.desk = desk
		_model = State(initialValue: CardReportModel(workspace: workspace, card: card))
	}

	private var format: MoneyFormat { workspace.format }

	var body: some View {
		page
			.dimsWhileReloading(model.isLoading)
			.loads(false, failure: model.failure, in: workspace) { await model.load() }
			.toolbar {
				ToolbarItem(placement: .primaryAction) {
					SpanPicker(selection: model.period, choices: model.periods, title: \.title, id: "cardReport.period") { period in
						Task { await model.choose(period) }
					}
				}
			}
			.task(id: workspace.changeCount) { await model.load() }
			.onFiscalYearChange { await model.load() }
			.containerIdentifier("cardReport")
	}

	@ViewBuilder private var page: some View {
		let title = model.card.title ?? model.card.rawKind
		let about = model.card.kind.flatMap(ReportCardWords.about)
		switch model.card.content {
		case .moneyWent(let card):
			PageScaffold(explainer: about) {
				PageSummary(title, .lead(figure(ReportCardWords.total, card.total, card.drill(.total)), context: ReportCardWords.dates(card.dates))) {
					ChangeLine(change: card.change, format: format, action: desk.opening(ReportCardWords.total, card.change, .total))
					let parts = MoneyPart.all(card, desk: desk)
					PartsBar(parts: parts)
					VStack(spacing: Spacing.s1) {
						ForEach(parts) { PartRow(part: $0, format: format) }
					}
				}
			} sections: {
				if card.empty {
					Text(ReportCardWords.empty(card).text).foregroundStyle(.textSecondary)
				}
				envelopes(ReportCardWords.spendingByEnvelope, card.spendingByEnvelope) { card.drill(.expenses, category: $0) }
				accounts(ReportCardWords.debtByAccount, card.debtByAccount) { card.drill(.debtTo(accountId: $0)) }
				envelopes(ReportCardWords.savingsByEnvelope, card.savingsByEnvelope) { card.drill(.savings, category: $0) }
				leftOut(CardNote.all(card, desk: desk, format: format))
				accounts(ReportCardWords.budgetMoves, card.budgetMoves, note: ReportCardWords.budgetMovesNote) { card.drill(.budgetMoves(accountId: $0)) }
			}
		case .netProfit(let card):
			PageScaffold(explainer: about) {
				PageSummary(title, .lead(
					figure(ReportCardWords.netProfit, card.netProfit, card.drill(.netProfit)),
					supporting: [
						figure(ReportCardWords.income, card.income, card.drill(.income)),
						figure(ReportCardWords.expenses, card.expenses, card.drill(.expenses))
					],
					context: ReportCardWords.dates(card.dates)
				)) {
					ChangeLine(change: card.change, format: format, judged: true, action: desk.opening(ReportCardWords.netProfit, card.change, .netProfit))
				}
			} sections: {
				if card.empty {
					Text(ReportCardWords.empty(card).text).foregroundStyle(.textSecondary)
				}
				leftOut(CardNote.all(card, desk: desk, format: format))
				GroupedRows {
					DetailRow(title: ReportCardWords.netProfitByMonth, id: "cardReport.netProfit") {
						workspace.go(to: .screen(.netProfit), arrival: .drill)
					}
					if let openMoneyWent {
						Divider().overlay(Color.separator).padding(.leading, Spacing.s4)
						DetailRow(title: ReportCardWords.whereItWent, id: "cardReport.moneyWent", action: openMoneyWent)
					}
				}
			}
		case .debtPaydown(let card):
			let owed = ReportCardWords.owedNotes(card, format: format)
			PageScaffold(explainer: about) {
				PageSummary(title, .lead(
					figure(ReportCardWords.debtPaydown, card.paydown, card.drill(.debtPaydown)),
					supporting: [SummaryFigure(id: "cardReport.owed", label: ReportCardWords.owed, value: .figure(format.amount(card.owed)), note: owed.isEmpty ? nil : owed.joined(separator: "\n"))],
					context: ReportCardWords.dates(card.dates)
				)) {
					ChangeLine(change: card.change, format: format, action: desk.opening(ReportCardWords.debtPaydown, card.change, .debtPaydown))
					if let added = ReportCardWords.addedInterest(card.addedInterest.amount, format: format) {
						Text(added)
							.foregroundStyle(.textSecondary)
							.accessibilityIdentifier("cardReport.addedInterest")
					}
				}
			} sections: {
				if card.empty {
					Text(ReportCardWords.noLoans.text).foregroundStyle(.textSecondary)
				} else if !card.accounts.isEmpty {
					VStack(alignment: .leading, spacing: Spacing.s2) {
						SectionTitle(ReportCardWords.debtByAccount)
						VStack(spacing: Spacing.s2) {
							ForEach(card.accounts, id: \.accountId) { loan in
								LoanRow(loan: loan, format: format, drill: card.drill(.debtTo(accountId: loan.accountId)), desk: desk)
								if loan.chargedInAccount {
									Text(ReportCardWords.interestCharged)
										.font(.text(.caption))
										.foregroundStyle(.textSecondary)
										.padding(.leading, Size.symbol + Spacing.s2)
										.frame(maxWidth: .infinity, alignment: .leading)
										.accessibilityIdentifier("cardReport.charged.\(loan.accountId)")
								}
							}
						}
						.card()
					}
				}
				leftOut(CardNote.all(card, desk: desk, format: format))
			}
		default:
			EmptyView()
		}
	}

	private func figure(_ label: String, _ figure: CardFigure, _ drill: ReportDrill) -> SummaryFigure {
		SummaryFigure(id: "cardReport.\(label)", label: label, value: .figure(format.amount(figure.amount)), action: desk.opening(label, figure.count, drill))
	}

	@ViewBuilder private func envelopes(_ title: String, _ rows: [CardEnvelope], drill: @escaping (DrillCategory) -> ReportDrill) -> some View {
		if !rows.isEmpty {
			section(title, rows: rows.map { row in
				let name = row.name ?? ReportCardWords.noEnvelope
				let category = row.categoryId.map { DrillCategory.category(id: $0) } ?? .uncategorized
				return Row(id: row.categoryId ?? "none", title: name, amount: row.figure.amount, action: desk.opening(name, row.figure.count, drill(category)))
			})
		}
	}

	@ViewBuilder private func accounts(_ title: String, _ rows: [CardAccount], note: String? = nil, drill: @escaping (String) -> ReportDrill) -> some View {
		if !rows.isEmpty {
			section(title, note: note, rows: rows.map {
				Row(id: $0.accountId, title: ReportCardWords.account($0.name, deleted: $0.deleted), amount: $0.figure.amount, action: desk.opening($0.name, $0.figure.count, drill($0.accountId)))
			})
		}
	}

	private struct Row: Identifiable {
		let id: String
		let title: String
		let amount: Int64
		let action: (() -> Void)?
	}

	private func section(_ title: String, note: String? = nil, rows: [Row]) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionHeader(title, subtitle: note).padding(.leading, Spacing.s1)
			GroupedRows {
				ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
					if index > 0 { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
					DetailRow(title: row.title, amount: format.amount(row.amount), id: "cardReport.row.\(row.id)", action: row.action)
				}
			}
		}
	}

	@ViewBuilder private func leftOut(_ notes: [CardNote]) -> some View {
		if !notes.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(ReportCardWords.notCounted)
				GroupedRows {
					ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
						if index > 0 { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
						CardNoteRow(note: note, showsTransactions: true)
							.padding(.horizontal, Spacing.s4)
							.padding(.vertical, Spacing.s2)
							.frame(minHeight: Size.row)
					}
				}
			}
			.containerIdentifier("cardReport.notCounted")
		}
	}
}

/// A row that opens what's behind it: a figure's transactions, or another report.
private struct DetailRow: View {
	let title: String
	var amount: String?
	let id: String
	var action: (() -> Void)?
	@State private var isHovering = false

	var body: some View {
		Button { action?() } label: {
			HStack(spacing: Spacing.s3) {
				Text(title).lineLimit(1).truncationMode(.tail)
				Spacer(minLength: Spacing.s3)
				if let amount {
					Text(amount).font(.figures(.body)).fixedSize()
				} else {
					Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.textTertiary).accessibilityHidden(true)
				}
			}
			.padding(.horizontal, Spacing.s4)
			.frame(height: Size.row)
			.background(isHovering && action != nil ? Color.surfaceHover : .clear)
			.contentShape(.rect)
		}
		.buttonStyle(.figure)
		.disabled(action == nil)
		.onHover { isHovering = $0 }
		.help(title)
		.accessibilityLabel([title, amount].compactMap(\.self).joined(separator: ", "))
		.accessibilityIdentifier(id)
	}
}
