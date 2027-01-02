import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Veritas's own report cards against the real core: the gallery, the editor, a card
/// opened as a report, and the fixes a card offers (RC-1 to RC-6).
@MainActor
struct RealCoreReportCardTests {
	static let october = AllFeatures.october

	/// Every card as stored: Actual's in the Actual file, and ours, which never go in it.
	private func stored(_ budget: RealBudget) async throws -> [[String]] {
		try await budget.sqlite("SELECT id, type, meta, x, y, width, height FROM dashboard WHERE tombstone = 0 ORDER BY id")
			+ ActualDatabase.rows(budget.directory.appending(path: "db.sqlite"), "SELECT * FROM report_cards ORDER BY id")
	}

	private func page(_ budget: RealBudget) async throws -> (model: DashboardModel, sheet: DashboardSheet) {
		let model = DashboardModel(workspace: budget.workspace)
		await model.load()
		return (model, try #require(model.sheet))
	}

	private static func actualsOwn(_ cards: [DashboardCard]) -> Set<String> {
		Set(cards.filter { !$0.rawKind.hasPrefix("veritas/") }.map(\.id))
	}

	private func settings(_ period: CardPeriod) -> WidgetConfig {
		var config = WidgetConfig.empty
		config.period = period
		return config
	}

	private func moneyWent(_ budget: RealBudget, _ period: CardPeriod = .year(year: 2026)) async throws -> MoneyWentCard {
		let config = settings(period)
		let card = try #require(await budget.workspace.report { try await $0.widgetPreview(nil, kind: .moneyWent, config: config, today: WorkspaceModel.today()) })
		guard case .moneyWent(let content) = card.content else { throw CancellationError() }
		return content
	}

	@Test func everyCardInTheGalleryDrawsOnARealBudgetAndNothingIsWritten() async throws {
		try await RealBudget.with { budget in
			let (_, sheet) = try await page(budget)
			let before = try await stored(budget)
			let reports = try #require(await budget.workspace.report { try await $0.customReports() })
			let gallery = CardGalleryModel(workspace: budget.workspace, sheet: sheet, reports: reports)
			var kinds = Set<WidgetKind>()
			for group in gallery.groups {
				gallery.group = group
				for choice in gallery.choices {
					kinds.insert(choice.kind)
					await gallery.draw(choice)
					guard case .drawn(let card)? = gallery.previews[choice.id] else {
						Issue.record("\(choice.title) didn't draw: \(String(describing: gallery.previews[choice.id]))")
						continue
					}
					#expect(card.kind == choice.kind)
				}
			}
			for kind in Set(sheet.cards.compactMap(\.kind)) where kind != .customReport {
				#expect(gallery.isPresent(CardChoice(kind: kind)), "\(kind) is on the page already")
			}
			#expect(kinds == Set(WidgetKind.allCases), "missing \(Set(WidgetKind.allCases).subtracting(kinds))")
			#expect(try await stored(budget) == before)
		}
	}

	@Test func theGalleryFindsACardByItsNameAndKeepsASelection() async throws {
		try await RealBudget.with { budget in
			let (_, sheet) = try await page(budget)
			let gallery = CardGalleryModel(workspace: budget.workspace, sheet: sheet, reports: [])
			#expect(!gallery.groups.contains(.reports), "no reports, no group for them")
			let first = try #require(gallery.chosen)
			gallery.moveSelection(by: -1)
			#expect(gallery.chosen == first, "there's nothing before the first")
			gallery.moveSelection(by: 1)
			#expect(gallery.chosen != first)
			gallery.query = "  net profit "
			gallery.settleSelection()
			#expect(gallery.chosen?.kind == .netProfit)
			#expect(Set(gallery.choices.map(\.id)).count == gallery.choices.count, "a card in two groups is listed once")
			gallery.query = "zzz"
			gallery.settleSelection()
			#expect(gallery.choices.isEmpty && gallery.chosen == nil)
		}
	}

	@Test func theEditorPreviewsWithoutWritingAndSavesOnce() async throws {
		try await RealBudget.with { budget in
			let (model, _) = try await page(budget)
			let own = settings(.month(month: Self.october))
			await model.add(.netProfit, config: own)
			let card = try #require(model.sheets.flatMap(\.cards).first { $0.kind == .netProfit && $0.config.period == own.period })
			let before = try await stored(budget)

			let editor = CardEditorModel(workspace: budget.workspace, card: card, kind: .netProfit)
			await editor.load()
			#expect(!editor.hasChanges)
			editor.config.period = .year(year: 2026)
			await editor.refresh()
			#expect(editor.failure == nil && editor.problem == nil)
			#expect(editor.preview?.content != card.content, "a year isn't October")
			#expect(editor.dates?.first == "2026-01-01")
			#expect(try await stored(budget) == before, "a preview never writes")

			let changes = budget.workspace.changeCount
			async let first = editor.save()
			async let second = editor.save()
			let saved = await [first, second]
			#expect(saved.filter { $0 }.count == 1, "a double-click saves once")
			#expect(budget.workspace.changeCount == changes + 1)
			await model.load()
			let drawn = model.sheets.flatMap(\.cards).first { $0.id == card.id }
			#expect(drawn?.config.period == .year(year: 2026))
			#expect(drawn?.content == editor.preview?.content, "the page draws what the preview showed")

			editor.reset()
			#expect(editor.config.period == nil || editor.config.period == .thisMonth, "Reset is a new card's settings")
			#expect(!editor.canReset)
		}
	}

	/// A save or an add that the working copy can't write: the editor keeps every setting, the page
	/// keeps its cards, and the same Save works once it can.
	@Test func aSaveTheDiskRefusesKeepsWhatWasTypedForACardOnThePageAndForANewOne() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let (model, sheet) = try await page(budget)
			let card = try #require(sheet.cards.first { $0.kind == .moneyWent })
			let editor = CardEditorModel(workspace: workspace, card: card, kind: .moneyWent)
			let adding = try #require(await model.editor(adding: CardChoice(kind: .netProfit)))
			var typed: [WidgetConfig] = []
			for (editor, name) in [(editor, "Outgoings"), (adding, "Last year")] {
				editor.config.name = name
				editor.config.period = .year(year: 2025)
				await editor.refresh()
				typed.append(editor.config)
			}
			try ActualDatabase.refuseWrites(to: "report_cards", in: budget.directory)

			#expect(await !editor.save())
			#expect(workspace.alert != nil, "it says the save failed")
			workspace.alert = nil
			#expect(await !model.add(adding.kind, config: adding.config))
			#expect(workspace.alert != nil, "it says the card wasn't added")
			workspace.alert = nil
			#expect([editor.config, adding.config] == typed)
			#expect(editor.hasChanges && editor.problem == nil && adding.problem == nil && !editor.isSaving)
			#expect(editor.preview?.config == typed[0], "the preview still shows what was typed")
			await model.load()
			#expect(model.sheet == sheet)

			try ActualDatabase.acceptWrites(to: "report_cards", in: budget.directory)
			#expect(await editor.save())
			#expect(await model.add(adding.kind, config: adding.config))
			await model.load()
			let cards = try #require(model.sheet).cards
			#expect(cards.count == sheet.cards.count + 1, "added once")
			#expect(cards.first { $0.id == card.id }?.config == typed[0])
			#expect(cards.first { $0.id == model.landed }?.config == typed[1])
		}
	}

	/// The page as someone leaves it, then the file opened on a Mac that has never seen it.
	@Test func aPageRearrangedInTheAppOpensTheSameFromItsFileOnAnotherMac() async throws {
		try await RealBudget.with { budget in
			let (model, sheet) = try await page(budget)
			let goals = try #require(sheet.cards.first { $0.kind == .goals })
			let bills = try #require(sheet.cards.first { $0.kind == .bills })
			let debt = try #require(sheet.cards.first { $0.kind == .debtPaydown })
			let actual = Self.actualsOwn(sheet.cards)

			let editor = try #require(await model.editor(adding: CardChoice(kind: .netProfit)))
			editor.config.name = "Last year"
			editor.config.period = .year(year: 2025)
			#expect(await model.add(editor.kind, config: editor.config))
			let added = try #require(model.landed)
			let edited = CardEditorModel(workspace: budget.workspace, card: debt, kind: .debtPaydown)
			edited.config.period = .lastMonths(count: 6)
			#expect(await edited.save())
			await model.load()
			await model.move(debt, down: true)
			await model.duplicate(try #require(model.sheet?.cards.first { $0.id == added }))
			#expect(await model.remove(bills))
			await model.move(goals, toPage: try #require(model.otherPages.first).id)
			await model.moveDashboard(by: 1)
			await model.load()
			let left = model.sheets
			#expect(budget.workspace.alert == nil, "\(String(describing: budget.workspace.alert))")
			#expect(left.map(\.id) != [sheet.id] && left.first?.id != sheet.id, "the page moved down one")
			let here = try #require(left.first { $0.id == sheet.id }).cards
			#expect(!here.contains { $0.id == goals.id || $0.id == bills.id })
			#expect(here.filter { $0.config.name == "Last year" }.count == 2)
			#expect(here.first { $0.id == debt.id }?.config.period == .lastMonths(count: 6))
			#expect(Self.actualsOwn(here) == actual, "Actual's own cards are all still there")
			let rows = try await budget.sqlite("SELECT type FROM dashboard WHERE tombstone = 0")
			#expect(!rows.isEmpty && !rows.joined().contains { $0.hasPrefix("veritas/") })

			let document = try budget.document
			await budget.workspace.closeBudget()
			let (library, panels) = RealBudget.library(in: budget.budgets.appending(path: "Another Mac", directoryHint: .isDirectory))
			let elsewhere = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
			await elsewhere.openDocument(document)
			try #require(elsewhere.phase == .open, "\(String(describing: elsewhere.alert))")
			let opened = DashboardModel(workspace: elsewhere)
			await opened.load()
			#expect(opened.sheets == left)
			await elsewhere.closeBudget()
		}
	}

	@Test func anOpenedCardReadsAnotherPeriodAndLeavesTheCardAlone() async throws {
		try await RealBudget.with { budget in
			let (model, _) = try await page(budget)
			await model.add(.moneyWent, config: settings(.month(month: Self.october)))
			let card = try #require(model.sheets.flatMap(\.cards).first { $0.kind == .moneyWent && $0.config.period == .month(month: Self.october) })
			let before = try await stored(budget)
			let report = CardReportModel(workspace: budget.workspace, card: card, thisMonth: AllFeatures.november)
			#expect(report.periods.contains(.month(month: Self.october)))
			#expect(Set(report.periods).count == report.periods.count)
			await report.choose(.year(year: 2026))
			#expect(report.card.content == .moneyWent(card: try await moneyWent(budget)))
			#expect(try await stored(budget) == before)
		}
	}

	@Test func sayingWhatAnEnvelopeIsForMovesItsMoneyAndUndoesInOneStep() async throws {
		try await RealBudget.with { budget in
			let before = try await moneyWent(budget)
			let envelope = try #require(before.unsortedEnvelopes.first { !$0.openGoal })
			let id = try #require(envelope.categoryId)
			let fix = KindFixModel(workspace: budget.workspace, subjects: [.init(categoryID: id, amount: envelope.figure.amount)], dates: "")
			await fix.load()
			#expect(fix.choice == nil && !fix.canSave, "nothing is chosen for the person")
			#expect(fix.choices.contains(.savings))
			await fix.choose(.savings)
			#expect(fix.canSave && fix.reclassifies != nil, "\(String(describing: fix.problem))")
			#expect(try await moneyWent(budget) == before, "asking what would change changes nothing")

			let changes = budget.workspace.changeCount
			async let first = fix.save()
			async let second = fix.save()
			let saved = await [first, second]
			#expect(saved.filter { $0 }.count == 1, "a double-click answers once")
			#expect(budget.workspace.changeCount == changes + 1)
			let after = try await moneyWent(budget)
			#expect(!after.unsortedEnvelopes.contains { $0.categoryId == id })
			#expect(after.savings.amount == before.savings.amount + envelope.figure.amount)
			#expect(after.spending.amount == before.spending.amount - envelope.figure.amount)
			#expect(after.total == before.total, "the same money left, under another name")
			await budget.workspace.undo()
			#expect(try await moneyWent(budget) == before, "one undo puts it all back")
		}
	}

	@Test func filingAPaymentTakesItOffTheLineAndUndoesInOneStep() async throws {
		try await RealBudget.with { budget in
			let drill = ReportDrill.card(first: "2026-01-01", last: "2026-12-31", line: .unsorted(categoryId: AllFeatures.emergencyFund))
			let waiting = try #require(await budget.workspace.report { try await $0.reportTransactions(drill) })
			let fix = PaymentFixModel(workspace: budget.workspace, drill: drill)
			await fix.load()
			#expect(fix.payments == waiting && waiting.count > 1)
			let payment = try #require(fix.payment)
			#expect(!fix.canSave, "it asks before it files")
			fix.purpose.answer = .other
			await fix.purpose.choose(AllFeatures.household)
			#expect(fix.canSave)

			let changes = budget.workspace.changeCount
			async let first = fix.save()
			async let second = fix.save()
			_ = await (first, second)
			#expect(budget.workspace.changeCount == changes + 1, "a double-click files one payment")
			let after = try #require(await budget.workspace.report { try await $0.reportTransactions(drill) })
			#expect(after.count == waiting.count - 1 && !after.contains { $0.id == payment.id })
			await budget.workspace.undo()
			#expect(await budget.workspace.report { try await $0.reportTransactions(drill) } == waiting)
		}
	}

	@Test func anEnvelopePickedAfterTheCheckIsTheOneItsFiledUnder() async throws {
		try await RealBudget.with { budget in
			let fix = PaymentFixModel(workspace: budget.workspace, drill: .card(first: "2026-01-01", last: "2026-12-31", line: .unsorted(categoryId: AllFeatures.emergencyFund)))
			await fix.load()
			let payment = try #require(fix.payment)
			fix.purpose.answer = .other
			await fix.purpose.choose(AllFeatures.household)
			try #require(await budget.workspace.perform(.renameCategory(categoryId: AllFeatures.household, name: "House")))
			await fix.purpose.refreshChoices()
			await fix.purpose.choose(AllFeatures.groceries)
			_ = await fix.save()
			#expect(await budget.workspace.report { try await $0.registerRow(payment.id) }?.categoryId == AllFeatures.groceries, "\(fix.problem ?? "")")
		}
	}

	@Test func aSplitsLineIsLeftToItsOwnTransaction() async throws {
		try await RealBudget.with { budget in
			let fix = PaymentFixModel(workspace: budget.workspace, drill: .card(first: "2026-01-01", last: "2026-12-31", line: .unreviewedOut))
			await fix.load()
			let line = try #require(fix.payment)
			#expect(fix.isSplitLine && fix.row?.id == line.parentId)
			fix.purpose.answer = .other
			await fix.purpose.choose(AllFeatures.household)
			#expect(!fix.canSave)
			#expect(await fix.save() == false)
			#expect(fix.editor() != nil, "its transaction opens instead")
		}
	}

	@Test func aReadThatOutlivesItsBudgetIsDropped() async throws {
		try await RealBudget.with { budget in
			let gate = HoldGate()
			gate.isClosed = true
			let started = HoldGate()
			let workspace = budget.workspace
			let read = Task { @MainActor in
				await workspace.attempt { _ -> Int in
					started.isClosed = true
					await gate.pass()
					return 1
				}
			}
			while !started.isClosed { await Task.yield() }
			let document = try budget.document
			await workspace.closeBudget()
			await workspace.reopen(document: document)
			gate.isClosed = false
			#expect(await read.value == nil, "an answer about the budget that closed never lands on the one that's open")
			#expect(try await workspace.attempt { _ in 2 }?.get() == 2)
		}
	}
}

/// Every page and dialog under Reports says so when it can't read, and Try Again reads it.
@MainActor
struct ReportFailureTests {
	private struct Page {
		let name: String
		let load: () async -> Void
		let failure: () -> LoadFailure?
	}

	private func pages(_ workspace: WorkspaceModel) async throws -> [Page] {
		let today = "2026-11-18"
		let october = AllFeatures.october
		let dashboard = DashboardModel(workspace: workspace), profit = NetProfitModel(workspace: workspace, thisMonth: october)
		let sankey = SankeyModel(workspace: workspace, thisMonth: october), standard = StandardReportModel(workspace: workspace, kind: .cashFlow, thisMonth: october)
		let custom = CustomReportsModel(workspace: workspace, thisMonth: october, choice: .custom(id: RealCoreReportTests.spendingByCategory))
		let statements = StatementsModel(workspace: workspace, today: today), tax = TaxSummaryModel(workspace: workspace, thisYear: 2026)
		let setup = TaxSetupModel(workspace: workspace)
		let forecast = ForecastModel(workspace: workspace, today: { today }), whatIfs = WhatIfsModel(workspace: workspace, today: { today })
		let wrapped = WrappedModel(workspace: workspace, year: 2026, today: today), archive = WrappedArchiveModel(workspace: workspace, today: today)
		let drill = ReportDrill.card(first: "2026-01-01", last: "2026-12-31", line: .total)
		let drilldown = DrilldownModel(workspace: workspace, title: "", drill: drill)
		let kinds = KindFixModel(workspace: workspace, subjects: [.init(categoryID: AllFeatures.emergencyFund, amount: 1)], dates: "")
		let payments = PaymentFixModel(workspace: workspace, drill: drill)
		let card = try #require(await workspace.report { try await $0.widgetPreview(nil, kind: .moneyWent, config: nil, today: today) })
		let opened = CardReportModel(workspace: workspace, card: card, thisMonth: october)
		let editor = CardEditorModel(workspace: workspace, card: card, kind: .moneyWent)
		return [
			Page(name: "dashboard", load: dashboard.load, failure: { dashboard.failure }),
			Page(name: "net profit", load: profit.load, failure: { profit.failure }),
			Page(name: "sankey", load: sankey.load, failure: { sankey.failure }),
			Page(name: "standard", load: standard.load, failure: { standard.failure }),
			Page(name: "custom", load: custom.load, failure: { custom.shownFailure }),
			Page(name: "statements", load: statements.load, failure: { statements.failure }),
			Page(name: "tax", load: tax.load, failure: { tax.failure }),
			Page(name: "tax setup", load: setup.load, failure: { setup.failure }),
			Page(name: "forecast", load: forecast.load, failure: { forecast.failure }),
			Page(name: "what-ifs", load: whatIfs.load, failure: { whatIfs.failure }),
			Page(name: "wrapped", load: wrapped.load, failure: { wrapped.failure }),
			Page(name: "wrapped archive", load: archive.load, failure: { archive.failure }),
			Page(name: "drilldown", load: drilldown.load, failure: { drilldown.failure }),
			Page(name: "kind fix", load: kinds.load, failure: { kinds.failure }),
			Page(name: "payment fix", load: payments.load, failure: { payments.failure }),
			Page(name: "opened card", load: opened.load, failure: { opened.failure }),
			Page(name: "card editor", load: editor.refresh, failure: { editor.failure })
		]
	}

	@Test func aReadThatFailsIsShownAndTryAgainClearsIt() async throws {
		try await RealBudget.with { budget in
			for page in try await pages(budget.workspace) {
				budget.workspace.sampleReadFailure = .Storage(message: "disk I/O error")
				await page.load()
				let first = try #require(page.failure(), "\(page.name) says it couldn't load")
				#expect(!first.pointsToBudgetCheck, "\(page.name)")
				await page.load()
				#expect(page.failure()?.pointsToBudgetCheck == true, "\(page.name): the same failure twice points to the budget check")
				budget.workspace.sampleReadFailure = nil
				await page.load()
				#expect(page.failure() == nil, "\(page.name) reads on Try Again")
			}
		}
	}

	@Test func aRefusedSaveLeavesTheCardOnShowAndCanBeTriedAgain() async throws {
		try await RealBudget.with { budget in
			let model = DashboardModel(workspace: budget.workspace)
			await model.load()
			await model.add(.netProfit)
			let saved = try #require(model.sheets.flatMap(\.cards).first { $0.kind == .netProfit })
			let editor = CardEditorModel(workspace: budget.workspace, card: saved, kind: .netProfit)
			editor.config.period = .lastMonths(count: 500)
			#expect(await editor.save() == false)
			#expect(editor.refusal != nil && editor.problem == nil && editor.preview != nil)
			#expect(editor.hasChanges && editor.problem == nil, "the same settings can be saved again")
			#expect(await editor.save() == false && editor.refusal != nil)
			editor.config.period = .lastMonths(count: 6)
			#expect(editor.refusal == nil)
			#expect(await editor.save())
		}
	}

	@Test func aPaymentWhoseEnvelopesCannotBeReadSaysSoAndTriesTheSamePaymentAgain() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let fix = PaymentFixModel(workspace: workspace, drill: .card(first: "2026-01-01", last: "2026-12-31", line: .unsorted(categoryId: AllFeatures.emergencyFund)))
			await fix.load()
			fix.purpose.answer = .other
			await fix.purpose.choose(AllFeatures.household)
			workspace.sampleReadFailure = .Storage(message: "disk I/O error")
			_ = await fix.save()
			let second = try #require(fix.payment)
			#expect(fix.index == 1 && fix.row == nil && fix.failure != nil, "no empty list of envelopes to choose from")
			workspace.sampleReadFailure = nil
			await fix.load()
			#expect(fix.payment == second, "the one after the filed payment isn't passed over")
			#expect(fix.failure == nil && fix.row != nil && !fix.purpose.envelopes.isEmpty)
		}
	}

	@Test func onePaymentsFailureIsGoneWhileTheNextOneLoads() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let fix = PaymentFixModel(workspace: workspace, drill: .card(first: "2026-01-01", last: "2026-12-31", line: .unsorted(categoryId: AllFeatures.emergencyFund)))
			await fix.load()
			workspace.sampleReadFailure = .Storage(message: "disk I/O error")
			await fix.load()
			#expect(fix.index == 0 && fix.failure != nil)
			workspace.sampleReadFailure = nil
			// Runs as far as its first wait before the next line, so the read can't have finished yet.
			let moving = Task.immediate { await fix.advance() }
			#expect(fix.index == 1)
			#expect(fix.row == nil, "the next one is still being read")
			#expect(fix.failure == nil, "nothing has gone wrong with this one")
			#expect(await moving.value)
			#expect(fix.failure == nil && fix.row != nil)
		}
	}

	@Test func aGalleryPreviewThatFailsCanBeTriedAgain() async throws {
		try await RealBudget.with { budget in
			let gallery = CardGalleryModel(workspace: budget.workspace, sheet: DashboardSheet(id: "p", name: "", cards: []), reports: [])
			let choice = try #require(gallery.choices.first)
			budget.workspace.sampleReadFailure = .Storage(message: "disk I/O error")
			await gallery.draw(choice)
			guard case .failed = gallery.previews[choice.id] else { Issue.record("no failure"); return }
			budget.workspace.sampleReadFailure = nil
			await gallery.retry(choice)
			guard case .drawn = gallery.previews[choice.id] else { Issue.record("still failed"); return }
		}
	}
}

/// Where a new card lands and what a narrow window draws, on made-up pages.
@MainActor
struct DashboardPlacementTests {
	private func card(_ id: String, _ x: Int64, _ y: Int64, _ width: Int64, _ height: Int64) -> DashboardCard {
		DashboardCard(id: id, kind: .markdown, rawKind: "markdown-card", x: x, y: y, width: width, height: height, config: .empty, content: .missingReport)
	}

	private func sheet(_ cards: [DashboardCard]) -> DashboardSheet { DashboardSheet(id: "p", name: "Page", cards: cards) }

	@Test func aNewCardFillsTheFirstGapAndMovesNothing() {
		let page = sheet([card("a", 0, 0, 4, 2), card("b", 8, 0, 4, 2), card("c", 0, 2, 12, 2)])
		let gap = page.firstGap(width: 4, height: 2, own: false)
		#expect((gap.x, gap.y) == (4, 0))
		let wide = page.firstGap(width: 6, height: 2, own: false)
		let after = sheet(page.cards + [card("new", wide.x, wide.y, 6, 2)]).rows
		#expect(page.rows.allSatisfy { after[$0.key] == $0.value }, "\(after)")
		#expect(after["new"] == 4, "too wide for the gap, it goes below")
	}

	@Test func anEmptyPageTakesACardAtItsTop() {
		let gap = sheet([]).firstGap(width: 4, height: 3, own: true)
		#expect((gap.x, gap.y) == (0, 0))
	}

	@Test func aNarrowPageDrawsTwoAcrossInReadingOrder() {
		let page = sheet([card("wide", 0, 4, 12, 2), card("right", 6, 0, 3, 4), card("left", 0, 0, 6, 4), card("last", 0, 6, 4, 2)])
		#expect(page.readingOrder.map(\.id) == ["left", "right", "wide", "last"])
		let narrow = page.narrowed
		#expect(narrow.cards.map(\.id) == ["left", "right", "wide", "last"])
		#expect(narrow.cards.map(\.x) == [0, 6, 0, 0])
		#expect(narrow.cards.map(\.width) == [6, 6, 12, 6])
		#expect(narrow.readingOrder.map(\.id) == page.readingOrder.map(\.id), "drawn in the order it's read")
	}
}
