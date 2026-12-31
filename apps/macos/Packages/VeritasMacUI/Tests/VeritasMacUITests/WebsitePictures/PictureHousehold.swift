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

	/// `asImported` stops on the import's upgrade page, before anything is set up.
	static func open<T>(asImported: Bool = false, _ body: (WorkspaceModel) async throws -> T) async throws -> T {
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
				library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), offersBankFile: true, panels: panels,
				bridgeRoot: scratch.appending(path: "bridge", directoryHint: .isDirectory), bridgeDefaults: bridgeDefaults,
				preferences: InMemoryDefaults()
			)
			await workspace.importActualZip(zip, skippingUpgrade: !asImported)
			do {
				try #require(workspace.phase == .open)
				if !asImported { try await prepare(workspace) }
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
	/// interest, goals, Wallet cards, tax categories, bill icons, what is paused or pinned, and cleared transfers. The notices that would cover a page are dismissed.
	static func prepare(_ workspace: WorkspaceModel) async throws {
		let accounts = AccountsModel(workspace: workspace)
		await accounts.load()
		func account(_ name: String) throws -> String {
			try #require(accounts.list?.accounts.first { $0.name == name }, "the household has \(name)").id
		}
		for (name, label) in [("Mortgage", "mortgage"), ("Car Loan", "auto_loan"), ("House", "house"), ("Brokerage", "brokerage"), ("Credit Card", "credit_card"), ("Travel Card", "credit_card")] {
			try #require(await workspace.perform(.setAccountType(accountId: try account(name), label: label)), "\(name) becomes \(label)")
		}
		let investing = try await Self.envelope("Investing", in: workspace)
		try #require(await workspace.perform(.setCategoryKind(categoryId: investing, kind: .savings)), "Investing counts as savings")
		for (name, rate, payment, day, lender) in [("Mortgage", "6.125", "2,447.24", UInt8(1), "Gablewick Home Loans"), ("Car Loan", "6.9", "412.00", UInt8(12), "Saltfinch Auto Finance")] {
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

		func wallet(_ command: WalletCommand, on day: String = today) async throws {
			try #require(await workspace.perform(.wallet(command: command, today: day)), "\(String(describing: workspace.alert))")
		}
		@discardableResult
		func card(_ card: NewCard, design: String) async throws -> String {
			let id = UUID().uuidString.lowercased()
			let look = CardLook(design: design, colorway: 0, picture: nil)
			try await wallet(.addCard(cardId: id, look: look, expiry: nil, card: card))
			return id
		}
		let bought = CardLoad(amount: 5_000, date: "2026-11-28", source: .alreadyHad, payee: nil, notes: nil)
		try await card(.storedValue(kind: .gift, name: "Paper Lantern Books", load: bought, envelope: .giftCards, followsPurchases: true), design: "books")
		let loaded = CardLoad(amount: 2_360, date: "2026-12-01", source: .alreadyHad, payee: nil, notes: nil)
		try await card(.storedValue(kind: .transit, name: "Tram Card", load: loaded, envelope: .none, followsPurchases: false), design: "crossing")
		try await card(.face(kind: .debit, name: "Everyday Debit", accountId: try account("Checking"), print: CardPrint(lastFour: "0077", nameOnCard: nil)), design: "kingfisher")
		let movies = CardLoad(amount: 2_500, date: "2026-11-20", source: .alreadyHad, payee: nil, notes: nil)
		try await card(.storedValue(kind: .gift, name: "Velvet Moth Cinema", load: movies, envelope: .giftCards, followsPurchases: true), design: "movies")
		let coffee = CardLoad(amount: 2_000, date: "2026-10-09", source: .alreadyHad, payee: nil, notes: nil)
		let cafe = try await card(.storedValue(kind: .gift, name: "Kettle Owl Cafe", load: coffee, envelope: .giftCards, followsPurchases: true), design: "coffee")
		let spent = CardPurchase(id: UUID().uuidString.lowercased(), amount: 2_000, date: "2026-11-24", payee: .named(name: "Kettle Owl Cafe"), categoryId: try envelope("Dining Out"), notes: nil, rest: nil)
		try await wallet(.recordPurchase(cardId: cafe, purchase: spent))
		try await wallet(.putAway(cardId: cafe), on: "2026-11-24")
		await workspace.refreshCards()
		let travel = try account("Travel Card")
		let face = try #require(workspace.cards.face(forAccount: travel), "the travel card has a face")
		try await wallet(.changeDesign(cardId: face.id, look: CardLook(design: "night-flight", colorway: 0, picture: nil)))

		for (name, bucket) in [("Charity", TaxBucket.charitable), ("Medical", .medical), ("Income", .w2Income)] {
			try #require(await workspace.perform(.setCategoryTaxBucket(categoryId: try envelope(name), bucket: bucket)), "\(name) counts toward \(bucket)")
		}

		let bills = BillsModel(workspace: workspace)
		await bills.load()
		for (name, loan) in [("Mortgage", "Mortgage"), ("Car Loan", "Car Loan")] {
			let bill = try #require(bills.bills.first { $0.name == name }, "the household has a \(name) bill")
			let loanID = try account(loan)
			let principal = TransferPurposeModel(workspace: workspace)
			await principal.load(envelopes: bills.names.categoryGroups)
			principal.answer = .debt
			await principal.choose(try envelope("Loan Principal"))
			try #require(principal.isAnswered, "\(name)'s principal has an envelope")
			await bills.edit(bill)
			bills.editing?.parties.to = .account(accountId: loanID)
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

		let checking = Pin.account(id: try account("Checking"))
		if !workspace.isPinned(checking) { workspace.togglePin(checking) }

		for name in ["Savings", "Brokerage", "Mortgage", "Car Loan", "Credit Card"] {
			let register = RegisterModel(workspace: workspace, scope: .account(accountId: try account(name)))
			await register.setFilter { $0.status = .uncleared; $0.to = "2026-12-09" }
			try #require(register.total < RegisterModel.pageSize, "\(name)'s older open rows fit one page")
			let settled = register.loadedRows.map(\.id)
			if !settled.isEmpty { try #require(await register.setCleared(settled, true), "\(name)'s older rows are cleared") }
		}

		try await useNewBudgetCards(workspace)

		workspace.dismissBillReminder()
		workspace.dismissals.dismiss(BackupFolderReminder.id, saying: BackupWords.folderBanner, lasts: .thisOpening)
	}

	/// The dashboard a budget made in Veritas opens with, set up on the imported one with Remove and Add Card.
	/// `PictureHouseholdTests` holds it to what setup makes.
	static func useNewBudgetCards(_ workspace: WorkspaceModel) async throws {
		let page = try #require(try await dashboard(of: workspace), "the household has a dashboard")
		for widget in page.widgets where WidgetKind(rawValue: widget.kind)?.isOwn != true {
			try #require(await workspace.change { try await $0.removeWidget(widget.id) } != nil, "\(widget.kind) comes off")
		}
		func lastYear(_ mode: String) -> WidgetConfig {
			var config = WidgetConfig.empty
			config.timeFrame = WidgetTimeFrame(mode: "sliding-window", start: "2026-01", end: "2026-12")
			config.mode = mode
			return config
		}
		for (kind, x, config) in [(WidgetKind.netWorth, Int64(0), lastYear("trend")), (.sankey, 4, lastYear("spent")), (.balanceForecast, 8, .empty)] {
			let added = await workspace.change { try await $0.addWidget(page: page.id, kind: kind, x: x, y: 0, width: 4, height: 3, config: config) }
			try #require(added != nil, "\(kind.rawValue) goes on")
		}
	}

	/// A budget made through setup in a scratch folder, answered the way the guide describes it, stopped at `step`.
	static func newBudget<T>(at step: OnboardingFlow.Step, _ body: (WorkspaceModel, OnboardingFlow) async throws -> T) async throws -> T {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-pictures-setup-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (library, panels) = RealBudgets.library(in: scratch)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), offersBankFile: true, panels: panels, preferences: InMemoryDefaults())
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		await flow.loadCurrencies()
		flow.choose(source: .fresh)
		var steps = 0
		while flow.step != step, steps < 20 {
			switch flow.step {
			case .basics: flow.setup.name = name
			case .income:
				flow.paycheckText = "2,400.50"
				flow.cadence = .twiceMonthly
			case .accounts:
				flow.setup.accounts = NewBudgetSetup.AccountDraft.suggestions.filter(\.isOn)
				flow.setup.accounts[0].balance = "3,200.00"
				flow.setup.accounts[1].balance = "1,500.00"
			default: break
			}
			await flow.advance()
			steps += 1
		}
		try #require(flow.step == step, "setup reaches \(step): \(flow.problem ?? "stopped at \(flow.step)")")
		let result = try await body(workspace, flow)
		await workspace.closeBudget()
		return result
	}

	static func dashboard(of workspace: WorkspaceModel) async throws -> DashboardPage? {
		try #require(await workspace.report { try await $0.dashboards(today: today, fiscalYearStart: DatePreferences.fiscalYearStart) }).first
	}
}
