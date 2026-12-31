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
		WebsitePicture(name: "close-envelope", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let screen = BudgetScreenModel(workspace: workspace, month: PictureHousehold.month)
				await screen.load()
				let fun = try #require(screen.groups.flatMap(\.envelopes).first { $0.name == "Fun Money" }, "the household has Fun Money")
				let close = screen.closer(for: fun.id, name: fun.name)
				await close.open()
				try #require(close.balance > 0, "Fun Money has money left")
				let row = try #require(close.addRow(), "the rest can be split")
				let dining = try #require(screen.groups.flatMap(\.envelopes).first { $0.name == "Dining Out" }, "the household has Dining Out")
				try #require(dining.available == -7_226, "Dining Out is 72.26 over, which the split covers")
				close.setPlace(BudgetPlace(categoryId: dining.id), for: row)
				close.rows.first { $0.id == row }?.field?.type("72.26")
				await close.refresh()
				try await dialog("close-envelope", size: .medium, identities: workspace.identities) { BudgetSplit(close) }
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
				let escrow = try await PictureHousehold.envelope("Tax & Insurance", in: workspace)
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
		},
		WebsitePicture(name: "settings-accent", appearances: [.light, .dark], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				try await dialog("settings-accent", [.light, .dark], size: .large, identities: workspace.identities) { SettingsPopup(model: workspace) }
			}
		},
		WebsitePicture(name: "import-bank-file", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let checking = try await PictureHousehold.account("Checking", in: workspace)
				let register = RegisterModel(workspace: workspace, scope: .account(accountId: checking))
				await register.load()
				let entered = try #require(
					register.loadedRows.filter {
						$0.payeeName != nil && $0.amount < 0 && $0.transferAccountId == nil && $0.scheduleId == nil && $0.date < PictureHousehold.today
					}.max { $0.date < $1.date },
					"Checking has a purchase to match"
				)
				let bankImport = ImportTransactionsModel(
					workspace: workspace, file: Data(bankFile(matching: entered).utf8), fileName: "december.qif",
					accountID: checking, accountName: "Checking", today: PictureHousehold.today
				)
				await bankImport.load()
				try await dialog("import-bank-file", size: ImportTransactionsSheet.size, identities: workspace.identities) { _ in
					let matched = try #require(bankImport.preview?.rows.first { $0.allowedActions.contains(.attach) }, "the hand-entered purchase is found")
					bankImport.choose(.attach, for: matched)
					try #require(bankImport.action(for: matched) == .attach, "it links to the entry")
				} content: {
					ImportTransactionsSheet(model: bankImport)
				}
			}
		},
		WebsitePicture(name: "import-ynab", appearances: [.light], drawsOnScreen: true) {
			let scratch = URL.temporaryDirectory.appending(path: "veritas-pictures-ynab-\(UUID().uuidString)", directoryHint: .isDirectory)
			defer { try? FileManager.default.removeItem(at: scratch) }
			let (library, panels) = RealBudgets.library(in: scratch)
			let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
			let ynab = YnabImportModel(workspace: workspace, library: library, files: ynabFiles, today: PictureHousehold.today)
			await ynab.load()
			ynab.choose(currency: "USD")
			await ynab.settle()
			ynab.next()
			try #require(ynab.step == .accounts, "the basics need nothing: \(ynab.blockers)")
			ynab.setKind(.checking, for: "Checking")
			ynab.acceptSuggested()
			await ynab.settle()
			try #require(ynab.canContinue, "both accounts have a type")
			try await dialog("import-ynab", size: .large, identities: workspace.identities) { YnabImportSheet(model: ynab) }
		}
	]

	/// A bank's December file for Checking: two new rows, a purchase already entered by hand a day earlier,
	/// and the opening balance QIF writes as a transfer to the same account.
	private static func bankFile(matching entered: RegisterRow) -> String {
		func qif(_ date: String) -> String {
			let parts = date.split(separator: "-")
			return "\(parts[1])/\(parts[2])/\(parts[0])"
		}
		func amount(_ minor: Int64) -> String { String(format: "%.2f", Double(minor) / 100) }
		let day = Calendar.current.date(byAdding: .day, value: 1, to: CivilDate.date(entered.date) ?? .now) ?? .now
		let after = CivilDate.text(day)
		return """
		!Type:Bank
		D12/01/2026
		T5000.00
		POpening Balance
		L[Checking]
		^
		D\(qif(after))
		T\(amount(entered.amount))
		P\(entered.payeeName ?? "")
		^
		D12/12/2026
		T-4.50
		PKettle Owl Cafe
		^
		D12/13/2026
		T-18.00
		PVelvet Moth Cinema
		^

		"""
	}

	/// A YNAB export with a checking account and a card, the card's payments under YNAB's own Credit Card Payments group.
	private static var ynabFiles: [YnabFile] {
		let register = [
			#""Account","Flag","Date","Payee","Category Group/Category","Category Group","Category","Memo","Outflow","Inflow","Cleared""#,
			#""Checking","","10/01/2026","Starting Balance","Inflow: Ready to Assign","Inflow","Ready to Assign","","$0.00","$2,500.00","Reconciled""#,
			#""Checking","","10/15/2026","Kiteknot Studio","Inflow: Ready to Assign","Inflow","Ready to Assign","","$0.00","$2,385.00","Cleared""#,
			#""Checking","","10/16/2026","Mossbell Market","Everyday: Groceries","Everyday","Groceries","","$84.12","$0.00","Cleared""#,
			#""Checking","","10/28/2026","Transfer : Everyday Card","Credit Card Payments: Everyday Card","Credit Card Payments","Everyday Card","","$315.88","$0.00","Cleared""#,
			#""Everyday Card","","10/09/2026","Kettle Owl Cafe","Everyday: Dining Out","Everyday","Dining Out","","$14.50","$0.00","Cleared""#,
			#""Everyday Card","","10/20/2026","Mossbell Market","Everyday: Groceries","Everyday","Groceries","","$301.38","$0.00","Cleared""#,
			#""Everyday Card","","10/28/2026","Transfer : Checking","","","","","$0.00","$315.88","Cleared""#,
		]
		let plan = [
			#""Month","Category Group/Category","Category Group","Category","Assigned","Activity","Available""#,
			#""Oct 2026","Everyday: Groceries","Everyday","Groceries","$400.00","-$385.50","$14.50""#,
			#""Oct 2026","Everyday: Dining Out","Everyday","Dining Out","$50.00","-$14.50","$35.50""#,
			#""Oct 2026","Credit Card Payments: Everyday Card","Credit Card Payments","Everyday Card","$0.00","$0.00","$0.00""#,
		]
		return [
			YnabFile(name: "Budget - Register.csv", bytes: Data(register.joined(separator: "\n").utf8)),
			YnabFile(name: "Budget - Plan.csv", bytes: Data(plan.joined(separator: "\n").utf8)),
		]
	}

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
