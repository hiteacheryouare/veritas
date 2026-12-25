import AppKit
import Observation
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The register's delete confirm. A click runs the confirm button through its
/// style, which closes the confirm; an accessibility press, as VoiceOver and
/// agent tools make, runs only the button's own action. That action has to
/// close the confirm too.
@MainActor
@Suite(.serialized, .processGlobals)
struct RegisterDeleteConfirmTests {
	@Observable final class Doomed {
		var rows: [RegisterRow] = []
	}

	private struct Deleting: View {
		@Bindable var doomed: Doomed
		let register: RegisterModel
		let workspace: WorkspaceModel

		var body: some View {
			Color.clear.confirmsDeletion(of: $doomed.rows, payments: [], in: register, workspace: workspace)
		}
	}

	private func register() async -> (WorkspaceModel, RegisterModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let register = RegisterModel(workspace: workspace, scope: .onBudget)
		await register.load()
		return (workspace, register)
	}

	@Test func theDeleteActionAloneDeletesTheRowClosesTheConfirmAndOffersUndo() async throws {
		let (workspace, register) = await register()
		let row = try #require(register.loadedRows.first { !$0.isTransfer && $0.lines.isEmpty })
		let doomed = Doomed()
		let toasts = ToastCenter()
		let window = TakeoverWindow { Deleting(doomed: doomed, register: register, workspace: workspace).environment(toasts) }
		defer { window.close() }
		doomed.rows = [row]
		#expect(await window.until { window.center.entries.count == 1 }, "the confirm opened")

		RegisterDeletion.delete(Binding(get: { doomed.rows }, set: { doomed.rows = $0 }), from: register, in: workspace, toasts: toasts)

		#expect(await window.until { window.center.entries.isEmpty }, "the confirm closed")
		#expect(await window.until { toasts.current?.message == "Deleted the transaction" }, "the toast offers it back")
		await register.load()
		#expect(!register.loadedRows.contains { $0.id == row.id }, "the row is gone")
	}

	@Test func pressingDeleteTheWayVoiceOverDoesDeletesTheRowAndClosesTheConfirm() async throws {
		let (workspace, register) = await register()
		let row = try #require(register.loadedRows.first { !$0.isTransfer && $0.lines.isEmpty })
		let doomed = Doomed()
		let toasts = ToastCenter()
		let window = TakeoverWindow { Deleting(doomed: doomed, register: register, workspace: workspace).environment(toasts) }
		defer { window.close() }
		doomed.rows = [row]
		#expect(await window.until { window.center.entries.count == 1 }, "the confirm opened")

		try await ConfirmButtonPressTests.press("register.delete.confirm", in: window)

		#expect(await window.until { window.center.entries.isEmpty }, "the confirm closed")
		#expect(await window.until { toasts.current?.message == "Deleted the transaction" }, "the toast offers it back")
		#expect(doomed.rows.isEmpty)
		await register.load()
		#expect(!register.loadedRows.contains { $0.id == row.id }, "the row is gone")
	}

	/// design/system.md: a confirm's question is followed by one sentence of consequence.
	@Test func everyDeleteSaysWhatGoesAndThatUndoBringsItBack() async throws {
		let (_, register) = await register()
		let rows = register.loadedRows
		let plain = rows.filter { !$0.isTransfer && $0.lines.isEmpty }
		let checking = try #require(plain.first { $0.accountName == "Checking" })
		let sameAccount = Array(plain.filter { $0.accountId == checking.accountId }.prefix(2))
		let elsewhere = try #require(plain.first { $0.accountId != checking.accountId })
		let transfer = try #require(rows.first { $0.isTransfer && $0.counterpartId != nil })
		let otherSide = try #require(rows.first { $0.id == transfer.counterpartId }, "both sides of a transfer are on budget")
		var payment = checking
		payment.lines = [
			RegisterLine(id: "principal-line", amount: -33_180, payeeId: "to-carloan", payeeName: "Car loan", categoryId: nil, categoryName: nil, notes: nil, transferAccountId: "carloan", counterpartId: "carloan-side"),
			RegisterLine(id: "interest-line", amount: -8_020, payeeId: nil, payeeName: nil, categoryId: "interest", categoryName: "Loan interest", notes: nil, transferAccountId: nil, counterpartId: nil)
		]
		var loanSide = checking
		loanSide.id = "carloan-side"

		#expect(RegisterDeletion.consequence(of: [checking], payments: []) == "This removes the transaction from Checking, and Undo brings it back.")
		#expect(RegisterDeletion.consequence(of: sameAccount, payments: []) == "This removes 2 transactions from Checking, and Undo brings them back.")
		#expect(RegisterDeletion.consequence(of: [checking, elsewhere], payments: []) == "This removes 2 transactions from 2 accounts, and Undo brings them back.")
		#expect(RegisterDeletion.consequence(of: [transfer], payments: []) == "The matching row in the other account goes too, and Undo brings both back.")
		#expect(RegisterDeletion.consequence(of: [transfer, checking], payments: []) == "The matching row in the other account goes too, and Undo brings them all back.")
		#expect(RegisterDeletion.consequence(of: [transfer, otherSide], payments: []).hasPrefix("This removes 2 transactions"), "both sides chosen take nothing extra")
		#expect(RegisterDeletion.consequence(of: [payment], payments: []) == "The matching row in the other account goes too, and Undo brings both back.", "a split's transfer line takes the loan's row with it (debt.md A.2)")
		#expect(RegisterDeletion.consequence(of: [payment, loanSide], payments: []).hasPrefix("This removes 2 transactions"), "unless the loan's row is chosen too")
		#expect(RegisterDeletion.consequence(of: [checking], payments: ["Checking: To Car loan 331.80, Loan interest 80.20"]) == "The whole payment goes too, and Undo brings it all back. Checking: To Car loan 331.80, Loan interest 80.20.")
		#expect(RegisterDeletion.consequence(of: [checking, elsewhere], payments: ["A", "B"]) == "The 2 payments these rows belong to go too, and Undo brings them all back. A. B.")
	}
}
