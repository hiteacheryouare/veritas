import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Everything a report card can open: the transactions behind a figure, the
/// fix for a line, and what an empty card offers. One per page, so a card's
/// buttons work the same on the dashboard and on the report it opens.
@MainActor
@Observable
final class CardDesk {
	let workspace: WorkspaceModel
	let accounts: AccountsModel
	let goals: GoalsScreenModel
	var drilldown: DrilldownModel?
	var kindFix: KindFixModel?
	var paymentFix: PaymentFixModel?
	var transaction: TransactionEditorModel?
	var isAddingLoan = false
	var isAddingGoal = false

	init(workspace: WorkspaceModel) {
		self.workspace = workspace
		accounts = AccountsModel(workspace: workspace)
		goals = GoalsScreenModel(workspace: workspace)
	}

	var canEdit: Bool { workspace.readOnly == nil }

	/// `nil` for a figure with no transactions, which opens nothing (RC-1.6).
	func opening(_ title: String, _ count: UInt64, _ drill: ReportDrill) -> (() -> Void)? {
		guard count > 0 else { return nil }
		return { [weak self] in self?.show(title, drill) }
	}

	/// The figure it's compared with, over its own dates (RC-1.6).
	func opening(_ title: String, _ change: CardChange?, _ line: NetProfitLine) -> (() -> Void)? {
		change.flatMap { opening(title, $0.before.count, .netProfit(first: $0.first, last: $0.last, line: line, category: nil)) }
	}

	func opening(_ title: String, _ change: CardChange?, _ line: CardLine) -> (() -> Void)? {
		change.flatMap { opening(title, $0.before.count, .card(first: $0.first, last: $0.last, line: line)) }
	}

	func show(_ title: String, _ drill: ReportDrill) {
		drilldown = DrilldownModel(workspace: workspace, title: title, caption: Self.dates(of: drill), drill: drill)
	}

	func fixKinds(_ subjects: [KindFixModel.Subject], dates: CardDates) {
		guard !subjects.isEmpty else { return }
		kindFix = KindFixModel(workspace: workspace, subjects: subjects, dates: ReportCardWords.dates(dates))
	}

	func filePayments(_ drill: ReportDrill, reason: String? = nil) {
		paymentFix = PaymentFixModel(workspace: workspace, drill: drill, reason: reason)
	}

	/// RC-6.5: a payment that isn't a transfer is fixed in its own editor.
	func editFirst(_ title: String, _ drill: ReportDrill) {
		Task {
			let workspace = workspace
			guard let first = await workspace.report({ try await $0.reportTransactions(drill) })?.first,
				let row = await workspace.report({ try await $0.registerRow(first.parentId ?? first.id) })
			else { return }
			transaction = TransactionEditorModel(workspace: workspace, accountID: row.accountId, editing: row)
		}
	}

	/// RC-3.1, with ST-11.6's confirm.
	func moveOffBudget(_ accountID: String) {
		Task { await accounts.requestFlip(accountID) }
	}

	private static func dates(of drill: ReportDrill) -> String? {
		switch drill {
		case .card(let first, let last, _), .netProfit(let first, let last, _, _): ReportCardWords.dates(first, last)
		default: nil
		}
	}
}

extension View {
	func cardDesk(_ desk: CardDesk) -> some View {
		modifier(CardDeskSheets(desk: desk))
	}
}

private struct CardDeskSheets: ViewModifier {
	@Bindable var desk: CardDesk

	func body(content: Content) -> some View {
		content
			.takeover(item: $desk.drilldown, size: .large) { DrilldownSheet(model: $0) }
			.takeover(item: $desk.kindFix, size: .small) { KindFixSheet(model: $0, desk: desk) }
			.takeover(item: $desk.paymentFix, size: .medium) { PaymentFixSheet(model: $0, desk: desk) }
			.takeover(item: $desk.transaction, size: .medium) { TransactionSheet(model: $0) }
			.takeover(isPresented: $desk.isAddingLoan, size: .small) { NewAccountSheet(model: desk.accounts, kind: .loan) }
			.takeover(isPresented: $desk.isAddingGoal, size: .medium) { NewGoalSheet(goals: desk.goals) }
			.takeover(item: Binding(get: { desk.accounts.flipConfirm }, set: { if $0 == nil { desk.accounts.cancelFlip() } }), size: .medium) {
				OffBudgetFlipSheet(model: desk.accounts, confirm: $0)
			}
	}
}
