import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Dialogs as they open over the window, cropped to the card. Each has an accent button, so each draws on screen.
@MainActor
enum SheetPictures {
	nonisolated static let all: [WebsitePicture] = [
		WebsitePicture(name: "move-money", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let move = MoveMoneyModel(workspace: workspace, fromID: try await PictureHousehold.account("Checking", in: workspace))
				await move.load()
				move.toID = try await PictureHousehold.account("Savings", in: workspace)
				move.typeAmount("200.00")
				await move.refreshPreview()
				try await dialog("move-money", size: .medium, identities: workspace.identities) { MoveMoneySheet(model: move) }
			}
		},
		WebsitePicture(name: "bill-editor", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let bills = BillsModel(workspace: workspace)
				await bills.load()
				await bills.edit(try #require(bills.bills.first { $0.name == "Internet" }, "the household has an internet bill"))
				var editing = try #require(bills.editing, "the internet bill opens")
				try #require(editing.draft.autoPost && editing.draft.amount == .exact(amount: 7_000), "70.00, added by itself")
				editing.draft.categoryId = try await PictureHousehold.envelope("Internet", in: workspace)
				editing.rule?.patterns = [.day(day: 3), .day(day: -1)]
				editing.rule?.end = .afterOccurrences(count: 24)
				try #require(editing.rule?.patterns.count == 2, "the bill repeats")
				try await dialog("bill-editor", size: .medium, identities: workspace.identities) { view in
					try await Picture.disclose("billEditor.more", showing: "billEditor.addPattern", in: view)
				} content: {
					BillEditor(model: bills, editing: editing)
				}
			}
		},
		WebsitePicture(name: "loan-details", appearances: [.light, .dark], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let loan = LoanDetailsModel(workspace: workspace, accountID: try await PictureHousehold.account("Car Loan", in: workspace), accountName: "Car Loan")
				await loan.load()
				try #require(loan.form != nil)
				try await dialog("loan-details", [.light, .dark], size: .small, identities: workspace.identities) { view in
					try await Picture.disclose("loan.more", showing: "loan.lender", in: view)
				} content: {
					LoanDetailsSheet(model: loan) {}
				}
			}
		},
		WebsitePicture(name: "bill-loan-pay", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let bills = BillsModel(workspace: workspace)
				await bills.load()
				let mortgage = try #require(bills.bills.first { $0.name == "Mortgage" }, "the household has a mortgage bill")
				let card = try #require(bills.card(mortgage.id))
				try #require(card.divides, "the mortgage bill splits into principal, interest and escrow")
				let pay = BillPayModel(card: card, model: bills)
				await pay.refresh()
				let interest = try await PictureHousehold.envelope("Mortgage Interest", in: workspace)
				let escrow = try await PictureHousehold.envelope("Property Tax & Insurance", in: workspace)
				for line in pay.lines {
					switch line.value.part {
					case .interest: pay.choose(envelope: interest, for: line)
					case .escrow:
						pay.choose(envelope: escrow, for: line)
						line.field?.type("512.00")
					default: break
					}
				}
				await pay.refresh()
				try await dialog("bill-loan-pay", size: .medium, identities: workspace.identities) { BillPaySheet(pay: pay, model: bills) }
			}
		},
		WebsitePicture(name: "refinance-split", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				let newMortgage = try #require(await accounts.createLoan(
					NewAccount(name: "New Mortgage", kind: .mortgage, startingBalance: 0),
					terms: LoanTerms(rateE8: nil, payment: nil, paymentDay: nil, lender: nil)
				))
				let screen = BudgetScreenModel(workspace: workspace, month: PictureHousehold.month)
				await screen.load()
				let loans = try #require(screen.groups.first { $0.name == "Loans" })
				try #require(await screen.createEnvelope(in: loans.id, named: "Interest and Fees"))
				let fees = try await PictureHousehold.envelope("Interest and Fees", in: workspace)
				let principal = try await PictureHousehold.envelope("Loan Principal", in: workspace)

				let deposit = TransactionEditorModel(workspace: workspace, accountID: try await PictureHousehold.account("Checking", in: workspace))
				await deposit.load()
				deposit.isDeposit = true
				deposit.typePayee("Closing agent")
				deposit.typeAmount("6,000.00")
				deposit.addSplitLine()
				let lender = try #require(deposit.lineAccounts.first { $0.transferAccountId == newMortgage })
				await deposit.choose(.account(payeeID: lender.id), for: deposit.splits[0])
				if deposit.splits[0].categoryID != principal { deposit.splits[0].categoryID = principal }
				await deposit.choose(.envelope(fees), for: deposit.splits[1])
				deposit.splits[0].amount.type("10,000.00")
				deposit.splits[1].amount.type("-4,000.00")
				try await dialog("refinance-split", size: .medium, identities: workspace.identities) { TransactionSheet(model: deposit) }
			}
		},
		WebsitePicture(name: "rule-editor", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let rules = RulesModel(workspace: workspace)
				await rules.load()
				let greenleaf = try #require(rules.rules.first { rule in
					rule.conditions.contains { if case .text(let text) = $0.value { text == "MOSSBELL" } else { false } }
				}, "the household has the Mossbell rule")
				rules.edit(greenleaf)
				try await dialog("rule-editor", size: .large, identities: workspace.identities) { RuleEditorSheet(model: rules) }
			}
		},
		WebsitePicture(name: "magic-money-consent", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let bridge = try #require(workspace.bridge)
				try await dialog("magic-money-consent", size: .medium, identities: workspace.identities) { AIAccessConsent(workspace: workspace, bridge: bridge) }
			}
		}
	]

	private static func dialog<Content: View>(
		_ name: String,
		_ appearances: [Picture.Appearance] = [.light],
		size: TakeoverSize,
		identities: IdentityDirectory,
		prepare: (NSView) async throws -> Void = { _ in },
		content: @escaping () -> Content
	) async throws {
		let window = TakeoverWindow(size: ScreenPicture.size) {
			PresentedOnce(size: size) { content().environment(\.identities, identities) }.tint(Color.accentFill).background(.surfaceWindow)
		}
		defer { window.close() }
		try #require(await window.until { !window.center.entries.isEmpty }, "\(name) opens")
		await window.settle(1)
		window.window.makeFirstResponder(nil)
		try await Picture.take(name, appearances, in: window, crop: .card, prepare: prepare)
	}
}
