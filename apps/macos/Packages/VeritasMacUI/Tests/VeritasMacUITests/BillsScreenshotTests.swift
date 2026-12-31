import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// The Bills screen on the stub budget, light and dark, into target/screenshots/bills.
@MainActor
@Suite(.serialized, .processGlobals)
struct BillsScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/bills")
		.standardizedFileURL
	static let size = CGSize(width: 1280, height: 900)
	static let narrowest = CGSize(width: PageMinimumWidthTests.available, height: 1_400)

	/// `VERITAS_SCREENSHOT_DAY=2026-11-15` draws the stub on its own day. It
	/// pins the whole process, so run this suite alone with it.
	init() {
		if let day = ProcessInfo.processInfo.environment["VERITAS_SCREENSHOT_DAY"] { AppClock.pin(day: day) }
	}

	private func loaded() async -> (WorkspaceModel, BillsModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = BillsModel(workspace: workspace)
		await model.load()
		return (workspace, model)
	}

	@Test func screen() async throws {
		let (workspace, model) = await loaded()
		let overview = try #require(model.overview)
		#expect(overview.needsYou.map(\.billId) == ["car", "electric"], "a missed bill, then one due today")
		#expect(overview.comingUp.map(\.billId) == ["music", "rent", "phone", "internet", "insurance"])
		#expect(overview.paychecks.map(\.billId) == ["paycheck"])
		#expect(overview.paidCards.map(\.billId) == ["rent", "phone", "internet", "paycheck"])
		try render(BillsScreen(workspace: workspace, model: model), named: "bills", size: CGSize(width: Self.size.width, height: 1_200))
		try render(BillsScreen(workspace: workspace, model: model), named: "bills-narrowest", size: Self.narrowest)
	}

	@Test func showingAccounts() async throws {
		let (workspace, model) = await loaded()
		AppPreferences.store.set(true, forKey: BudgetPreferences.billsShowDetailsKey)
		defer { AppPreferences.store.removeObject(forKey: BudgetPreferences.billsShowDetailsKey) }
		try render(BillsScreen(workspace: workspace, model: model), named: "bills-accounts", size: CGSize(width: Self.size.width, height: 1_200))
	}

	@Test func payPopover() async throws {
		let (_, model) = await loaded()
		let cards = model.cards
		let electric = try #require(cards.first { $0.billId == "electric" })
		let paycheck = try #require(cards.first { $0.billId == "paycheck" })
		for (card, name) in [(electric, "bills-pay"), (paycheck, "bills-receive")] {
			let words = try await drawPopover(card, model, named: name)
			#expect(!words.contains { $0.hasPrefix(BillWords.theOther("")) }, "the whole amount leaves nothing to ask about: \(words)")
		}
	}

	/// 60.00 toward 90.00, then the card, the rest's popover and one date's own amount.
	@Test func payingPartOfABill() async throws {
		let (workspace, model) = await loaded()
		let electric = try #require(model.card("electric"))
		try await drawPopover(electric, model, typing: "60.00", says: [BillWords.theOther("30.00"), "Still due", "That's all"], named: "bills-pay-short")
		let short = BillPayModel(card: electric, model: model)
		short.amount.type("60.00")
		#expect(await short.save())
		let part = try #require(model.card("electric"))
		#expect(part.partPaid?.paid == 6_000)
		try render(BillsScreen(workspace: workspace, model: model), named: "bills-part-paid", size: CGSize(width: Self.size.width, height: 1_200))
		try await drawPopover(part, model, named: "bills-pay-rest")
		model.amending = BillsModel.Amending(source: "card", billId: "rent", name: "Rent", date: "2026-12-01", amount: 165_000)
		try render(BillAmountPopover(amending: try #require(model.amending), model: model).background(.surfaceRaised), named: "bills-date-amount", size: CGSize(width: BillPayPopover.width, height: 180))
	}

	@Test func payingALoan() async throws {
		let (_, model) = await loaded()
		let car = try #require(model.card("car"))
		#expect(car.divides)
		let read = BillPayModel(card: car, model: model)
		await read.refresh()
		let envelope = try #require(model.names.category(read.lines.first(where: \.isPrincipal)?.value.categoryId))
		let says = [BillWords.howMuchIsInterest, BillWords.principal, "331.80", BillWords.part(.interest), BillWords.about, "80.20", "Budget 331.80 in \(envelope)"]
		let words = try await draw(named: "bills-pay-loan", size: CGSize(width: TakeoverSize.medium.width, height: 620), says: says) {
			let pay = BillPayModel(card: car, model: model)
			return (BillPaySheet(pay: pay, model: model), { pay.canSave })
		}
		#expect(words.contains { $0.contains(envelope) && !$0.hasPrefix("Budget") }, "the Principal row and the checkbox name one envelope: \(words)")
	}

	@Test func aBillWithLinesAndOneThatPaysALoan() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("internet")))
		var editing = try #require(model.editing)
		editing.draft.lines = [
			BillLine(amount: nil, payeeId: nil, categoryId: "internet", notes: nil), BillLine(amount: 2_000, payeeId: nil, categoryId: "hobbies", notes: nil),
			BillLine(amount: 1_500, payeeId: "to-savings", categoryId: nil, notes: nil)
		]
		let next = BillWords.nextDates(["2026-12-03", "2026-12-31"])
		try await draw(named: "editor-split", size: CGSize(width: TakeoverSize.medium.width, height: 1_000), says: [BillWords.theRest, "35.00", next]) {
			(BillEditor(model: model, editing: editing), { true })
		}
		await model.edit(try #require(model.bill("car")))
		let loan = try #require(model.editing)
		let words = try await draw(named: "editor-loan", size: CGSize(width: TakeoverSize.medium.width, height: 760), says: [BillWords.principal, "Car loan payment"]) {
			(BillEditor(model: model, editing: loan), { true })
		}
		#expect(!words.contains("Envelope"), "Principal takes the envelope's place: \(words)")
	}

	/// The editor in the shapes the stub can't give it, through the real core.
	@Test func theEditorInEachShape() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = try await Self.withALoan(workspace)
			let checking = BillParty.account(accountId: TakeoverJourneyTests.checking)
			let savings = BillParty.account(accountId: try #require(model.names.accounts.first { $0.name == "Rainy day" }).id)
			let person = BillParty.payee(payeeId: try #require(model.names.payees.first { $0.transferAccountId == nil }).id)

			@MainActor func new(_ filing: BillFiling, _ name: String, _ happens: BillHappens, from: BillParty, to: BillParty) async throws -> BillEditing {
				await model.startNew(filing)
				var editing = try #require(model.editing)
				editing.turn(to: happens)
				(editing.parties.from, editing.parties.to) = (from, to)
				editing.draft.name = name
				editing.draft.amount = .exact(amount: happens == .getPaid ? 18_000 : -18_000)
				#expect(await model.read(&editing))
				return editing
			}
			await model.startNew(.bill)
			let blank = try #require(model.editing)
			try await drawEditor(blank, model, named: "editor-new", says: [BillWords.pay])
			let shapes = [
				("editor-scheduled-pay", try await new(.scheduled, "Winter tires", .paySomeone, from: checking, to: person)),
				("editor-scheduled-get-paid", try await new(.scheduled, "Deposit back", .getPaid, from: person, to: checking)),
				("editor-scheduled-move", try await new(.scheduled, "Top up savings", .moveMoney, from: checking, to: savings)),
				("editor-bill-money-in", try await new(.bill, "Roommate's share", .getPaid, from: person, to: checking))
			]
			for (name, editing) in shapes {
				let title = try #require(editing.draft.name)
				try await drawEditor(editing, model, named: name, says: ["180.00", title])
			}
		}
	}

	/// Before the interest is split off, after, and Save without an envelope for the principal. Nothing is saved.
	@Test(arguments: [false, true]) func splittingOffTheInterest(_ isSmallest: Bool) async throws {
		try await withAllFeaturesBudget { workspace in
			let model = try await Self.withALoan(workspace)
			let loan = try #require(model.names.accounts.first { $0.name == "Boat loan" }).id
			let draft = BillDraft(
				name: "Boat payment", payeeId: try #require(model.names.payees.first { $0.transferAccountId == TakeoverJourneyTests.checking }).id, accountId: loan,
				amount: .exact(amount: 30_000), date: .repeat(repeat: BillRepeat(start: model.today, interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never)),
				categoryId: nil, autoPost: false
			)
			try #require(await workspace.perform(.createBill(billId: nil, bill: draft)))
			await model.load()
			let bill = try #require(model.bills.first { $0.name == "Boat payment" })
			await model.edit(bill)
			let editing = try #require(model.editing)
			let window = editorWindow(editing, model, height: isSmallest ? WorkspaceWindow.minimumSize.height : 900)
			defer { window.close() }
			let suffix = isSmallest ? "-smallest-window" : ""
			try await picture("editor-split-off-before" + suffix, window, says: [BillWords.comesOffTheLoan("300.00")])
			try await ConfirmButtonPressTests.press("billEditor.splitInterest", in: window)
			try await picture("editor-split-off-after" + suffix, window, says: [BillWords.keepWhole, BillWords.principal])
			try await ConfirmButtonPressTests.press("billEditor.save", in: window)
			try await picture("editor-principal-empty" + suffix, window, says: [BillWords.chooseEnvelope])
			await model.load()
			#expect(model.bills.first { $0.id == bill.id } == bill)
		}
	}

	private static func withALoan(_ workspace: WorkspaceModel) async throws -> BillsModel {
		let session = try #require(workspace.session)
		_ = try await session.createAccount(NewAccount(name: "Rainy day", kind: .savings, startingBalance: 100_000), loan: nil)
		_ = try await session.createAccount(NewAccount(name: "Boat loan", kind: .loan, startingBalance: 500_000), loan: LoanTerms(rateE8: 6_000_000, payment: 30_000, paymentDay: nil, lender: nil))
		let model = BillsModel(workspace: workspace)
		await model.load()
		return model
	}

	private func editorWindow(_ editing: BillEditing, _ model: BillsModel, height: CGFloat = 900) -> TakeoverWindow {
		TakeoverWindow(size: CGSize(width: WorkspaceWindow.minimumSize.width, height: height)) {
			PresentedOnce(size: .medium) { BillEditor(model: model, editing: editing) }
		}
	}

	private func drawEditor(_ editing: BillEditing, _ model: BillsModel, named name: String, says expected: [String]) async throws {
		let window = editorWindow(editing, model)
		defer { window.close() }
		try await picture(name, window, says: expected)
	}

	private func picture(_ name: String, _ window: TakeoverWindow, says expected: [String]) async throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		_ = try await ConfirmButtonPressTests.enabled("billEditor.save", in: window)
		var words: [String] = []
		let isShown = await window.until {
			words = ConfirmButtonPressTests.spoken(in: window.host)
			return expected.allSatisfy { part in words.contains { $0.contains(part) } }
		}
		try #require(isShown, "\(name) doesn't say all of \(expected): \(words)")
		window.window.makeFirstResponder(nil)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			window.window.appearance = NSAppearance(named: appearance)
			await window.settle(0.6)
			let bitmap = try #require(window.host.bitmapImageRepForCachingDisplay(in: window.host.bounds))
			window.host.cacheDisplay(in: window.host.bounds, to: bitmap)
			try #require(bitmap.representation(using: .png, properties: [:])).write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}

	/// A bank row toward a bill, in both reviews, through the real core.
	@Test func aBankRowTowardABill() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let payee = try #require(model.names.payees.first { $0.transferAccountId == nil })
			await model.startNew(.bill)
			model.editing?.draft.name = "Cabin rent"
			model.editing?.other = model.names.party(payee.id)
			model.editing?.own = .account(accountId: TakeoverJourneyTests.checking)
			model.editing?.draft.amount = .exact(amount: 50_000)
			#expect(await model.save(), "\(String(describing: model.editing?.problem))")
			let csv = CsvImportModel(
				workspace: workspace, file: Data("Date,Description,Amount\n\(model.today),\(payee.name),-200.00".utf8), fileName: "bank.csv",
				source: .bank(accountID: TakeoverJourneyTests.checking, accountName: "Checking"), today: model.today
			)
			await csv.load()
			for (column, role) in [CsvRole.date, .payee, .amount].enumerated() { await csv.setRole(role, forColumn: column) }
			await csv.edit { $0.dateFormat = .yearMonthDay }
			await csv.continueFromMapper()
			let row = try #require(csv.needsChoice.first?.row)
			var answers = csv.bills
			answers.take(row, true)
			csv.answer(answers)
			let size = CGSize(width: TakeoverSize.large.width, height: 540)
			try render(CsvReviewStep(model: csv).padding(Spacing.s6), named: "import-toward-bill", size: size, settle: 0.8)
		}
	}

	@Test func calendar() async throws {
		let (workspace, model) = await loaded()
		let calendar = BillCalendarModel(workspace: workspace)
		await calendar.load()
		for (name, size) in [("bills-calendar", Self.size), ("bills-calendar-wide", CGSize(width: 1_440 - Size.sidebar - 1, height: 1_000)), ("bills-calendar-narrowest", Self.narrowest)] {
			try render(BillsScreen(workspace: workspace, model: model, calendar: calendar, showsCalendar: true), named: name, size: size)
		}
	}

	/// Six bills on one day: rows say how many more there are, and tiles wrap.
	@Test func crowdedDay() async throws {
		let (workspace, model) = await loaded()
		let electric = try #require(model.bill("electric")?.draft)
		for name in ["Water", "Gas", "Trash", "Renters insurance", "Dance class"] {
			var bill = electric
			bill.name = name
			bill.date = .repeat(repeat: BillRepeat(start: "2026-11-15", interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never))
			#expect(await workspace.perform(.createBill(billId: nil, bill: bill)))
		}
		await model.load()
		let calendar = BillCalendarModel(workspace: workspace)
		await calendar.select("2026-11-15")
		await calendar.load()
		try #require(calendar.day("2026-11-15")?.entries.count == 6)
		for (name, size) in [("bills-calendar-crowded", Self.size), ("bills-calendar-crowded-narrowest", Self.narrowest)] {
			try render(BillsScreen(workspace: workspace, model: model, calendar: calendar, showsCalendar: true), named: name, size: size)
		}
	}

	@Test func automations() async throws {
		let (workspace, _) = await loaded()
		let model = BillsModel(workspace: workspace, page: .automations)
		await model.load()
		let overview = try #require(model.automations)
		#expect(overview.needsYou.map(\.billId) == ["savings-move"], "a repeating move filed as scheduled")
		#expect(overview.comingUp.map(\.billId) == ["tires"])
		#expect(overview.finished.map(\.id) == ["gym-fee", "amazon-order"])
		try render(AutomationsScreen(workspace: workspace, model: model), named: "automations", size: Self.size)
		try render(AutomationsScreen(workspace: workspace, model: model), named: "automations-narrowest", size: Self.narrowest)
	}

	@Test func iconPicker() async throws {
		let picture = try Self.picture()
		for (tab, icon) in [("symbol", IconChoice.icon("house")), ("emoji", .icon("🎧")), ("picture", .image(picture))] {
			try render(IconPicker(name: "Rent", icon: icon) { _ in nil }, named: "icon-picker-\(tab)", size: CGSize(width: TakeoverSize.medium.width, height: 640))
		}
	}

	/// A flat square, as someone's uploaded picture.
	static func picture(side: Int = 256) throws -> Data {
		let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
		NSGraphicsContext.saveGraphicsState()
		defer { NSGraphicsContext.restoreGraphicsState() }
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
		NSColor.systemTeal.setFill()
		NSRect(x: 0, y: 0, width: side, height: side).fill()
		NSColor.white.setFill()
		NSBezierPath(ovalIn: NSRect(x: side / 4, y: side / 4, width: side / 2, height: side / 2)).fill()
		return try #require(bitmap.representation(using: .png, properties: [:]))
	}

	/// A budget whose every name is long, through the real core.
	@Test func longNames() async throws {
		try await ClippedTextTests.withLongNames { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			try render(BillsScreen(workspace: workspace, model: model), named: "bills-long-names", size: Self.narrowest)
			let calendar = BillCalendarModel(workspace: workspace)
			await calendar.load()
			try render(BillsScreen(workspace: workspace, model: model, calendar: calendar, showsCalendar: true), named: "bills-calendar-long-names", size: Self.narrowest)
			let automations = BillsModel(workspace: workspace, page: .automations)
			await automations.load()
			try render(AutomationsScreen(workspace: workspace, model: automations), named: "automations-long-names", size: Self.narrowest)
			let bill = try #require(model.bills.first { $0.draft?.payeeId != nil && $0.draft?.accountId != nil && $0.draft?.categoryId != nil } ?? model.bills.first { $0.draft != nil })
			await model.edit(bill)
			let editing = try #require(model.editing)
			try render(BillEditor(model: model, editing: editing), named: "editor-long-names", size: CGSize(width: TakeoverSize.medium.width, height: 900))
			try await drawLongSplit(editing, in: model)
			try await drawLongPartPaid(in: workspace, model: model)
		}
	}

	/// A long envelope that takes the rest, and a loan with an envelope of its own.
	private func drawLongSplit(_ editing: BillEditing, in model: BillsModel) async throws {
		let long = model.names.categoryGroups.filter { !$0.hidden && !$0.isIncome }.flatMap(\.envelopes).filter { !$0.hidden && $0.name.contains(ClippedTextTests.typed) }
		try #require(long.count > 1)
		let loan = try #require(SplitTarget.accounts(payees: model.names.payees, accounts: model.names.accounts, besides: editing.draft.accountId).first { payee in
			model.names.accounts.contains { $0.id == payee.transferAccountId && $0.offBudget && $0.total < 0 }
		}, "a loan to pay")
		var split = editing
		split.draft.amount = .exact(amount: -300_000)
		split.draft.lines = [
			BillLine(amount: nil, payeeId: nil, categoryId: long[0].id, notes: nil), BillLine(amount: 120_000, payeeId: loan.id, categoryId: long[1].id, notes: nil)
		]
		var frames: [String: CGRect] = [:]
		let words = try await draw(named: "editor-split-long-names", size: CGSize(width: TakeoverSize.medium.width, height: 1_000), says: [BillWords.theRest, "1,800.00", long[0].name, loan.name, long[1].name]) {
			(BillEditor(model: model, editing: split).environment(\.frameReported) { frames[$0] = $1 }, { true })
		}
		let (account, envelope) = (try #require(frames["billEditor.line.account"]), try #require(frames["billEditor.line.envelope"]))
		#expect(abs(account.maxX - envelope.maxX) < 0.5, "the envelope's pop-up ends where the account's does")
		#expect(words.contains(BillWords.addSplitLine))
	}

	/// A long envelope beside its notes, and an account outside the budget with its envelope and notes below.
	@Test func aSplitTransactionWithLongNames() async throws {
		try await ClippedTextTests.withLongNames { workspace in
			let model = TransactionEditorModel(workspace: workspace, accountID: TakeoverJourneyTests.checking)
			await model.load()
			model.typeAmount("300.00")
			model.addSplitLine()
			let long = model.envelopes.filter { !$0.isIncome }.flatMap(\.envelopes).filter { !$0.hidden && $0.name.contains(ClippedTextTests.typed) }
			try #require(long.count > 1 && model.splits.count == 2)
			let outside = try #require(model.lineAccounts.first { model.isOutsideBudget($0.id) })
			await model.choose(.envelope(long[0].id), for: model.splits[0])
			await model.choose(.account(payeeID: outside.id), for: model.splits[1])
			model.splits[1].categoryID = long[1].id
			for (line, amount) in zip(model.splits, ["180.00", "120.00"]) { line.amount.type(amount) }
			model.splits[1].notes = "Extra this month"
			var frames: [String: CGRect] = [:]
			try await draw(named: "transaction-split-long-names", size: CGSize(width: TakeoverSize.medium.width, height: 720), says: [long[0].name, outside.name, long[1].name]) {
				(TransactionSheet(model: model).environment(\.frameReported) { frames[$0] = $1 }, { true })
			}
			let envelope = try #require(frames["transaction.line.target"])
			#expect(envelope.width > 179, "the notes leave a long envelope name \(envelope.width) pt")
		}
	}

	private func drawLongPartPaid(in workspace: WorkspaceModel, model: BillsModel) async throws {
		let missed = try #require(model.cards.first { $0.flow == .out && !$0.divides && abs($0.postsAmount ?? 0) > 200 && $0.name?.contains(ClippedTextTests.typed) == true }, "a bill with a long name")
		let water = "Water and sewer \(ClippedTextTests.typed)"
		#expect(await workspace.perform(.createBill(billId: nil, bill: BillDraft(
			name: water, payeeId: try #require(model.names.payees.first { $0.transferAccountId == nil }).id, accountId: TakeoverJourneyTests.checking, amount: .exact(amount: -8_450),
			date: .repeat(repeat: BillRepeat(start: model.today, interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never)), categoryId: nil, autoPost: false
		))))
		let tuition = "Tuition \(ClippedTextTests.typed)"
		#expect(await workspace.perform(.createBill(billId: nil, bill: BillDraft(
			name: tuition, payeeId: try #require(model.names.payees.first { $0.transferAccountId == nil }).id, accountId: TakeoverJourneyTests.checking, amount: .between(low: -120_000, high: -150_000),
			date: .once(date: model.today), categoryId: nil, autoPost: false, filedAs: .bill
		))))
		await model.load()
		let due = try #require(model.cards.first { $0.name == water })
		let between = try #require(model.cards.first { $0.name == tuition })
		for (card, amount) in [(missed, "1.00"), (due, "1.00"), (between, "1,000.00")] {
			let pay = BillPayModel(card: card, model: model)
			pay.amount.type(amount)
			pay.rest = BillRest.stillDue
			#expect(await pay.save(), "\(model.problem(for: card.billId) ?? "")")
			#expect(model.card(card.billId)?.partPaid != nil)
		}
		#expect(BillWords.cardWord(try #require(model.card(due.billId))) == "still due")
		var cards = try [missed, due, between].map { try #require(model.card($0.billId)) }
		var widest = cards[2]
		widest.partPaid = BillPartPaid(paid: 100_000, amount: BillFigure(low: 120_000, high: 150_000, about: false, noAmountCount: 0))
		#expect(BillWords.note(widest, today: model.today, format: model.format) == "1,000.00 of 1,200.00 to 1,500.00 paid")
		cards.append(widest)
		var problems: [String] = []
		for (index, card) in cards.enumerated() {
			let view = BillCardView(card: card, model: model, showsDetails: true, isSelected: false, paying: .constant(nil))
			problems += try await ClippedTextTests.problems("Card \(index)", view, width: BillsScreen.cardWidth, height: BillCardView.minHeight)
		}
		#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		try render(BillsScreen(workspace: workspace, model: model), named: "bills-part-paid-long-names", size: Self.narrowest)
	}

	@Test func monthlyEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("internet")))
		let editing = try #require(model.editing)
		#expect(editing.rule?.patterns.count == 2)
		let next = BillWords.nextDates(["2026-12-03", "2026-12-31"])
		try await draw(named: "editor-monthly", size: CGSize(width: TakeoverSize.medium.width, height: 760), says: [next]) {
			(BillEditor(model: model, editing: editing), { true })
		}
	}

	/// BL-5 rule 13: every active income bill says a hand-typed deposit is
	/// counted twice; expense, paused and ended bills don't, and Dismiss lasts the session.
	@Test func anIncomeBillWarnsThatATypedDepositCountsTwice() async throws {
		let (_, model) = await loaded()
		#expect(model.bills.filter(BillsModel.warnsOfDoubleCount).map(\.id) == ["paycheck"])
		await model.edit(try #require(model.bill("paycheck")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-income-counted-twice", size: CGSize(width: TakeoverSize.medium.width, height: 820))
		model.dismissedCountedTwice.insert("paycheck")
		try render(BillEditor(model: model, editing: editing), named: "editor-income-dismissed", size: CGSize(width: TakeoverSize.medium.width, height: 820))
	}

	@Test func estimateEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("electric")))
		var editing = try #require(model.editing)
		editing.draft.autoPost = true
		try render(BillEditor(model: model, editing: editing), named: "editor-estimate", size: CGSize(width: TakeoverSize.medium.width, height: 760))
	}

	@Test func extraSettingsEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("phone")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-extra-settings", size: CGSize(width: TakeoverSize.medium.width, height: 760))
	}

	@Test func customRuleEditor() async throws {
		let (_, model) = await loaded()
		await model.edit(try #require(model.bill("rent")))
		let editing = try #require(model.editing)
		try render(BillEditor(model: model, editing: editing), named: "editor-custom-rule", size: CGSize(width: TakeoverSize.medium.width, height: 760))
	}

	@discardableResult
	private func drawPopover(_ card: BillCard, _ model: BillsModel, typing typed: String? = nil, says expected: [String] = [], named name: String) async throws -> [String] {
		try await draw(named: name, size: CGSize(width: BillPayPopover.width, height: 320), says: expected) {
			let pay = BillPayModel(card: card, model: model)
			if let typed { pay.amount.type(typed) }
			return (BillPayPopover(pay: pay, model: model) {}.background(.surfaceRaised), { pay.canSave })
		}
	}

	/// Draws a view that asks the core for what it shows, once it says all of `expected` and `isReady`, and returns every word on it.
	/// `render` blocks the main actor, so such a view would be drawn before its answer. Each appearance makes its own,
	/// because a model two windows share loses its answer when the first one closes.
	@discardableResult
	private func draw(named name: String, size: CGSize, says expected: [String], _ make: () -> (view: some View, isReady: () -> Bool)) async throws -> [String] {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		AccentSelection.shared.choice = .default
		let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:")
		(NSApplication.shared as NSObject).perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
		defer { (NSApplication.shared as NSObject).perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
		var words: [String] = []
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let (view, isReady) = make()
			let host = NSHostingView(rootView: view.tint(Color.accent).background(.surfaceWindow))
			host.frame.size = size
			let window = KeyWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			window.alphaValue = 0
			window.ignoresMouseEvents = true
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			window.orderFrontRegardless()
			defer { window.close() }
			let missing = {
				host.layoutSubtreeIfNeeded()
				_ = window.accessibilityHitTest(window.convertPoint(toScreen: CGPoint(x: host.bounds.midX, y: host.bounds.midY)))
				words = ConfirmButtonPressTests.spoken(in: host)
				return expected.filter { part in !words.contains { $0.contains(part) } }
			}
			let end = ContinuousClock.now + .seconds(60)
			while !isReady() || !missing().isEmpty, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
			try await Task.sleep(for: .milliseconds(600))
			let left = missing()
			try #require(isReady() && left.isEmpty, "\(name)-\(suffix) is \(isReady() ? "ready" : "still waiting") and doesn't say \(left): \(words)")
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			try #require(bitmap.representation(using: .png, properties: [:])).write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
		return words
	}

	func render(_ view: some View, named name: String, size: CGSize, settle: TimeInterval = 0.4) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		AccentSelection.shared.choice = .default
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accent).background(.surfaceWindow))
			host.frame.size = size
			let window = KeyWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(settle))
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
