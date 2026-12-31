import Foundation
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// Our Budget, the household every website picture shows: fixtures/synthetic/pictures.zip through the
/// real core, in a scratch folder, on Monday, December 14, 2026.
@MainActor
enum PictureHousehold {
	nonisolated static let today = "2026-12-14"
	static let month = Month(year: 2026, month: 12)
	static let name = "Our Budget"
	static let zip = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../../fixtures/synthetic/pictures.zip")
		.standardizedFileURL

	static func open<T>(_ body: (WorkspaceModel) async throws -> T) async throws -> T {
		AppPreferences.store.set(false, forKey: SeasonalSettings.enabledKey)
		if Picture.asked != nil { AppClock.pin(day: today) }
		defer { AppPreferences.store.removeObject(forKey: SeasonalSettings.enabledKey) }
		return try await AppClock.$override.withValue(AppClock(day: today)) {
			let scratch = URL.temporaryDirectory.appending(path: "veritas-pictures-\(UUID().uuidString)", directoryHint: .isDirectory)
			defer { try? FileManager.default.removeItem(at: scratch) }
			try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
			let zip = scratch.appending(path: "\(name).zip")
			try FileManager.default.copyItem(at: Self.zip, to: zip)

			let (library, panels) = RealBudgets.library(in: scratch)
			let suite = "veritas-pictures-bridge-\(UUID().uuidString)"
			let bridgeDefaults = try #require(UserDefaults(suiteName: suite))
			defer { bridgeDefaults.removePersistentDomain(forName: suite) }
			let workspace = WorkspaceModel(
				library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels,
				bridgeRoot: scratch.appending(path: "bridge", directoryHint: .isDirectory), bridgeDefaults: bridgeDefaults,
				preferences: InMemoryDefaults()
			)
			await workspace.importActualZip(zip)
			do {
				try #require(workspace.phase == .open)
				try await prepare(workspace)
				let result = try await body(workspace)
				await workspace.closeBudget()
				return result
			} catch {
				await workspace.closeBudget()
				throw error
			}
		}
	}

	static func account(_ name: String, in workspace: WorkspaceModel) async throws -> String {
		let accounts = AccountsModel(workspace: workspace)
		await accounts.load()
		return try #require(accounts.list?.accounts.first { $0.name == name }, "the household has \(name)").id
	}

	static func envelope(_ name: String, in workspace: WorkspaceModel) async throws -> String {
		let screen = BudgetScreenModel(workspace: workspace, month: month)
		await screen.load()
		return try #require(screen.groups.flatMap(\.envelopes).first { $0.name == name }, "the household has \(name)").id
	}

	/// What only Veritas keeps, set up the way a person would: account types, savings envelopes, loan terms, savings
	/// interest, goals, Wallet cards, tax categories, bill icons, what is paused, and cleared transfers. The notices that would cover a page are dismissed.
	static func prepare(_ workspace: WorkspaceModel) async throws {
		let accounts = AccountsModel(workspace: workspace)
		await accounts.load()
		func account(_ name: String) throws -> String {
			try #require(accounts.list?.accounts.first { $0.name == name }, "the household has \(name)").id
		}
		for (name, label) in [("Mortgage", "mortgage"), ("Car Loan", "auto_loan"), ("House", "house"), ("Brokerage", "brokerage"), ("Credit Card", "credit_card")] {
			try #require(await workspace.perform(.setAccountType(accountId: try account(name), label: label)), "\(name) becomes \(label)")
		}
		let investing = try await Self.envelope("Investing", in: workspace)
		try #require(await workspace.perform(.setCategoryKind(categoryId: investing, kind: .savings)), "Investing counts as savings")
		for (name, rate, payment, day, lender) in [("Mortgage", "6.125", "1,935.24", UInt8(1), "Ashgrove Home Lending"), ("Car Loan", "6.9", "412.00", UInt8(12), "Tidewater Auto Finance")] {
			let terms = LoanTermsModel(workspace: workspace)
			terms.rateText = rate
			terms.payment.type(payment)
			terms.paymentDay = day
			terms.lender = lender
			try #require(await terms.save(to: try account(name), having: terms.linesToRead), "\(name)'s terms: \(terms.problem ?? "no reason given")")
		}

		let screen = BudgetScreenModel(workspace: workspace, month: month)
		await screen.load()
		func envelope(_ name: String) throws -> String {
			try #require(screen.groups.flatMap(\.envelopes).first { $0.name == name }, "the household has \(name)").id
		}

		let savings = try account("Savings")
		let interest = try #require(await workspace.report { try await $0.accountInterest(savings, today: WorkspaceModel.today()) })
		let settings = SavingsInterestModel(workspace: workspace, accountID: savings, accountName: "Savings", form: try #require(interest.savings), isOnBudget: true)
		await settings.load()
		settings.rateText = "3.90"
		settings.basis = .apy
		settings.posting = .askMe
		settings.lastArrived = try #require(CivilDate.date("2026-05-31"))
		settings.categoryID = try envelope("Interest")
		try #require(await settings.save(), "savings interest: \(settings.problem ?? "no reason given")")

		for (name, target, date) in [("Japan Trip", "15,000.00", "2027-09-30"), ("New Laptop", "1,800.00", "2027-03-31"), ("Winter Tires", "900.00", "2026-11-30"), ("Vet Bill", "340.00", "2025-07-31")] {
			let goal = screen.turnIntoGoalEditor(for: try envelope(name))
			await goal.load()
			goal.target.type(target)
			goal.hasDate = true
			goal.date = try #require(CivilDate.date(date))
			try #require(await goal.create(), "\(name) becomes a goal: \(goal.refusal ?? goal.problem ?? "no reason given")")
		}

		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		for (name, icon) in [("Japan Trip", "🗾"), ("New Laptop", "laptopcomputer"), ("Winter Tires", "snowflake")] {
			let goal = try #require(goals.open.first { $0.name == name })
			try #require(await goals.setIcon(goal, to: icon) { Issue.record("\(name): \($0)") })
		}
		try await AppClock.$override.withValue(AppClock(day: "2025-08-02")) {
			let closer = goals.closer(for: try #require(goals.open.first { $0.name == "Vet Bill" }))
			await closer.open()
			try #require(await closer.save(having: closer.linesToRead), "the vet bill's goal closes: \(closer.problem ?? "no reason given")")
		}

		func card(_ card: NewCard, design: String) async throws {
			let look = CardLook(design: design, colorway: 0, picture: nil)
			try #require(await workspace.perform(.wallet(command: .addCard(cardId: UUID().uuidString.lowercased(), look: look, expiry: nil, card: card), today: today)), "\(String(describing: workspace.alert))")
		}
		let bought = CardLoad(amount: 5_000, date: "2026-11-28", source: .alreadyHad, payee: nil, notes: nil)
		try await card(.storedValue(kind: .gift, name: "Paper Lantern Books", load: bought, envelope: .giftCards, followsPurchases: true), design: "books")
		let loaded = CardLoad(amount: 2_360, date: "2026-12-01", source: .alreadyHad, payee: nil, notes: nil)
		try await card(.storedValue(kind: .transit, name: "Metro Card", load: loaded, envelope: .none, followsPurchases: false), design: "crossing")
		try await card(.face(kind: .debit, name: "Everyday Debit", accountId: try account("Checking"), print: CardPrint(lastFour: "0077", nameOnCard: nil)), design: "kingfisher")

		for (name, bucket) in [("Charity", TaxBucket.charitable), ("Medical", .medical), ("Income", .w2Income)] {
			try #require(await workspace.perform(.setCategoryTaxBucket(categoryId: try envelope(name), bucket: bucket)), "\(name) counts toward \(bucket)")
		}

		let bills = BillsModel(workspace: workspace)
		await bills.load()
		for (name, loan) in [("Mortgage", "Mortgage"), ("Car Loan", "Car Loan")] {
			let bill = try #require(bills.bills.first { $0.name == name }, "the household has a \(name) bill")
			let loanID = try account(loan)
			let payee = try #require(bills.names.payees.first { $0.transferAccountId == loanID }, "\(loan) can be paid")
			let principal = TransferPurposeModel(workspace: workspace)
			await principal.load(envelopes: bills.names.categoryGroups)
			principal.answer = .debt
			await principal.choose(try envelope("Loan Principal"))
			try #require(principal.isAnswered, "\(name)'s principal has an envelope")
			await bills.edit(bill)
			bills.editing?.draft.payeeId = payee.id
			bills.editing?.draft.categoryId = principal.categoryID
			try #require(await bills.save(principal: principal), "\(name) pays \(loan): \(String(describing: bills.editing?.problem))")
		}
		func bill(_ name: String, in model: BillsModel) throws -> BillSummary {
			try #require(model.bills.first { $0.name == name }, "the household has a \(name) bill")
		}
		try #require(await bills.file(try bill("Chimney Inspection", in: bills).id, as: .bill), "the chimney inspection is a bill")
		for (name, icon) in [("Mortgage", "house"), ("Car Loan", "car"), ("Internet", "wifi"), ("Electric", "bolt"), ("Water", "drop"), ("Phone", "iphone"), ("Flicker Plus", "tv"), ("Gym", "dumbbell"), ("Car Insurance", "shield"), ("Chimney Inspection", "flame"), ("Paycheck", "banknote"), ("School Paycheck", "graduationcap")] {
			try #require(await bills.setIcon(try bill(name, in: bills).id, .icon(icon)) { Issue.record("\(name): \($0)") })
		}
		try #require(await bills.pause(try bill("Gym", in: bills).id), "the gym is paused")
		let automations = BillsModel(workspace: workspace, page: .automations)
		await automations.load()
		try #require(await automations.pause(try bill("Cash Allowance", in: automations).id), "the cash allowance is paused")

		for name in ["Savings", "Brokerage", "Mortgage", "Car Loan"] {
			let register = RegisterModel(workspace: workspace, scope: .account(accountId: try account(name)))
			await register.load()
			try #require(register.loadedRows.count < RegisterModel.pageSize, "\(name) fits one page")
			let settled = register.loadedRows.filter { !$0.cleared && $0.date < "2026-12-10" }.map(\.id)
			if !settled.isEmpty { try #require(await register.setCleared(settled, true), "\(name)'s older rows are cleared") }
		}

		workspace.dismissBillReminder()
		workspace.dismissals.dismiss(BackupFolderReminder.id, saying: BackupWords.folderBanner, lasts: .thisOpening)
	}
}
