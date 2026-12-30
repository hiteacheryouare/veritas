import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasKit
@testable import VeritasMacUI

/// A press of Save asks only for something the dialog has a row for, and Save is on to be pressed.
@MainActor
@Suite(.serialized, .processGlobals)
struct SaveAsksForWhatIsThereTests {
	private typealias Press = ConfirmButtonPressTests
	private typealias J = TakeoverJourneyTests

	/// Draws the dialog without a window, and finds an element in it.
	@MainActor
	final class Drawn {
		/// AppKit's own field, for a row that gives it no name.
		static let amount = "amount"
		let host: NSView

		init(_ view: some View) {
			host = NSHostingView(rootView: view.frame(width: 640, height: 1_400))
			host.frame = CGRect(x: 0, y: 0, width: 640, height: 1_400)
		}

		/// What's there already, with no waiting for it.
		func now(_ identifier: String) -> NSObject? { Press.element(identifier, in: host) }

		func elementNow(_ identifier: String) async throws -> NSObject? {
			_ = try await element(Self.nothing)
			return now(identifier)
		}

		func press(_ element: NSObject) { _ = element.perform(NSSelectorFromString("accessibilityPerformPress")) }

		/// The text fields holding or hinting at `text`, from the top.
		func fields(_ text: String) -> [NSTextField] {
			TakeoverWindow.views(in: host, of: NSTextField.self)
				.filter { $0.isEditable && ($0.stringValue == text || $0.placeholderString == text) }
				.sorted { host.convert($0.bounds, from: $0).minY < host.convert($1.bounds, from: $1).minY }
		}

		func type(_ text: String, in field: NSTextField) async throws {
			field.stringValue = text
			field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
			try await Task.sleep(for: .milliseconds(300))
			host.layoutSubtreeIfNeeded()
		}

		private static let nothing = "nothing has this name"

		var amountField: NSTextField? { TakeoverWindow.textField(in: host) { $0 is FocusingTextField } }

		func element(_ identifier: String) async throws -> NSObject? {
			let assistive = NSSelectorFromString("accessibilitySetValue:forAttribute:"), app = NSApplication.shared as NSObject
			app.perform(assistive, with: true as NSNumber, with: "AXEnhancedUserInterface")
			defer { app.perform(assistive, with: false as NSNumber, with: "AXEnhancedUserInterface") }
			for _ in 0..<40 {
				if identifier == Self.amount, let field = amountField { return field }
				host.layoutSubtreeIfNeeded()
				_ = host.accessibilityHitTest(CGPoint(x: 320, y: 700))
				if let found = Press.element(identifier, in: host) { return found }
				try await Task.sleep(for: .milliseconds(25))
			}
			return nil
		}
	}

	/// `row` answers what a press of `save` would ask for. `nil` when Save is off because the dialog already says why, or there's nothing to save.
	private func expect(_ row: String?, _ says: String, _ canSave: Bool, _ lines: LinesToRead, save: String, in view: some View, _ location: SourceLocation = #_sourceLocation) async throws {
		#expect(!canSave && lines.asksForMissing == (row != nil), "\(says)", sourceLocation: location)
		let drawn = Drawn(view)
		let button = try #require(try await drawn.element(save), "\(save) is drawn", sourceLocation: location)
		#expect(Press.isEnabled(button) == (row != nil), "Save, for \(says)", sourceLocation: location)
		if let row {
			#expect(lines.missing?.says == says, sourceLocation: location)
			#expect(try await drawn.element(row) != nil, "\(row) is there to answer \(says)", sourceLocation: location)
		}
	}

	static func giftCard(in workspace: WorkspaceModel) async throws -> WalletCard {
		let id = UUID().uuidString.lowercased(), today = WorkspaceModel.today()
		try #require(await workspace.perform(.wallet(command: .addCard(
			cardId: id, look: CardLook(design: "coffee", colorway: 0, picture: nil), expiry: nil,
			card: .storedValue(kind: .gift, name: "Corner Coffee", load: CardLoad(amount: 2_450, date: today, source: .alreadyHad, payee: nil, notes: nil), envelope: .giftCards, followsPurchases: true)
		), today: today)), "\(String(describing: workspace.alert))")
		return try #require(workspace.cards.card(id))
	}

	@Test func aCardsMoney() async throws {
		try await withAllFeaturesBudget { workspace in
			let card = try await Self.giftCard(in: workspace)
			@MainActor func check(_ row: String?, _ says: String, _ model: CardMoneyModel, _ location: SourceLocation = #_sourceLocation) async throws {
				try await expect(row, says, model.canSave, model.linesToRead, save: "cardMoney.save", in: CardMoneySheet(model: model), location)
			}
			let load = CardMoneyModel(workspace: workspace, card: card, action: .load)
			try await check(nil, "still loading", load)
			await load.load()
			try await check("cardMoney.source", WalletFormWords.chooseWhereItCameFrom, load)
			for (kind, row) in [(CardMoneySource.Kind.gift, "incomeEnvelope"), (.employer, "incomeEnvelope"), (.promotion, "incomeEnvelope"), (.refund, "refundEnvelope")] {
				load.source.kind = kind
				load.source.incomeEnvelopeID = nil
				try await check("cardMoney.\(row)", BillWords.chooseEnvelope, load)
			}
			load.source.kind = .bought
			load.source.paidFromID = nil
			try await check("cardMoney.paidFrom", WalletFormWords.choosePaidFrom, load)
			load.source.paidFromID = J.checking
			load.source.fee.type("1.00")
			try await check("cardMoney.feeEnvelope", BillWords.chooseEnvelope, load)
			load.source.fee.type("")
			load.amount.type("9000000.00")
			await load.refreshPreview()
			if load.linesToRead.missing != nil {
				let isShown = load.refusal != nil
				try await check(isShown ? nil : "cardMoney.budgetFrom", WalletFormWords.chooseBudgetFrom, load)
			}

			var bare = card
			(bare.envelopeId, bare.envelopeWorks) = (nil, false)
			let update = CardMoneyModel(workspace: workspace, card: bare, action: .updateBalance)
			await update.load()
			try await check(nil, "nothing to update", update)
			update.amount.type("20.00")
			await update.refreshPreview()
			try await check("cardMoney.envelope", BillWords.chooseEnvelope, update)

			var counted = bare
			(counted.kind, counted.account) = (.transit, nil)
			let reload = CardMoneyModel(workspace: workspace, card: counted, action: .load)
			await reload.load()
			reload.source.paidFromID = nil
			try await check("cardMoney.paidFrom", WalletFormWords.choosePaidFrom, reload)
			reload.source.paidFromID = J.checking
			try await check("cardMoney.envelope", BillWords.chooseEnvelope, reload)
		}
	}

	@Test func aCardsForm() async throws {
		try await withAllFeaturesBudget { workspace in
			let card = try await Self.giftCard(in: workspace)
			@MainActor func open(_ purpose: CardFormModel.Purpose, _ kind: CardKind = .gift) async throws -> CardFormModel {
				let form = CardFormModel(workspace: workspace, purpose: purpose, kind: kind) { _, _ in "coffee" }
				await form.load()
				try #require(form.isLoaded)
				return form
			}
			@MainActor func check(_ row: String?, _ says: String, _ form: CardFormModel, _ location: SourceLocation = #_sourceLocation) async throws {
				try await expect(row, says, form.canSave, form.linesToRead, save: "cardForm.save", in: CardFormSheet(model: form), location)
			}
			for kind in [CardKind.gift, .transit] {
				let form = try await open(.add, kind)
				try await check("cardForm.name", WalletFormWords.enterCardName, form)
				#expect(form.previewWords.name == WalletFormWords.namePlaceholder(kind), "the example it names is on the card")
				form.name = "Harbor Books"
				form.envelope = nil
				try await check("cardForm.envelope", BillWords.chooseEnvelope, form)
			}
			for kind in [CardKind.credit, .debit] {
				let form = try await open(.add, kind)
				try await check("cardForm.account", WalletFormWords.chooseCardAccount, form)
			}
			let everyday = try await open(.add, .debit)
			everyday.choose(account: CardFormModel.Account(id: J.checking, name: "Checking", refusal: nil, balance: 0))
			everyday.name = ""
			try await check("cardForm.name", WalletFormWords.enterCardName, everyday)
			everyday.name = "Everyday"

			let made = try await open(.makeCard(accountID: J.savings, name: "Savings")), edited = try await open(.edit(card)), added = try await open(.add)
			added.name = "Harbor Books"
			for form in [everyday, made, edited, added] {
				form.expiryKind = .day
				form.expires.month = 4
				try await check("cardForm.expiryDay", WalletFormWords.finishExpiry(["day", "year"]), form)
				try await check("cardForm.expiryYear", WalletFormWords.finishExpiry(["day", "year"]), form)
				try await check("cardForm.expiryKind", WalletFormWords.finishExpiry(["day", "year"]), form)
				(form.expires.month, form.expires.year) = (nil, 2028)
				try await check("cardForm.expiryMonth", WalletFormWords.finishExpiry(["month", "day"]), form)
			}

			added.expiryKind = .none
			for (kind, row) in [(CardMoneySource.Kind.gift, "incomeEnvelope"), (.employer, "incomeEnvelope"), (.promotion, "incomeEnvelope"), (.refund, "refundEnvelope")] {
				added.source.kind = kind
				added.source.incomeEnvelopeID = nil
				try await check("cardForm.\(row)", BillWords.chooseEnvelope, added)
			}
			added.source.kind = .bought
			try await check("cardForm.paidFrom", WalletFormWords.choosePaidFrom, added)
			added.source.paidFromID = J.checking
			added.source.fee.type("1.00")
			try await check("cardForm.feeEnvelope", BillWords.chooseEnvelope, added)

			var ride = card
			(ride.kind, ride.envelopeId, ride.envelopeWorks) = (.transit, nil, false)
			let switching = try await open(.edit(ride))
			switching.count(.whenLoaded)
			try await check("cardForm.switchEnvelope", BillWords.chooseEnvelope, switching)
		}
	}

	@Test func movingMoney() async throws {
		try await InterestScreens.on {
			@MainActor func check(_ row: String?, _ says: String, _ model: MoveMoneyModel, _ location: SourceLocation = #_sourceLocation) async throws {
				try await expect(row, says, model.canSave, model.linesToRead, save: model.interestToUse == nil ? "moveMoney.save" : "moveMoney.keepTyped", in: MoveMoneySheet(model: model), location)
			}
			let move = MoveMoneyModel(workspace: try await InterestScreens.workspace(.plain), fromID: "checking")
			try await check(nil, "still loading", move)
			await move.load()
			try await check("moveMoney.to", "Choose an account to move the money to.", move)
			move.toID = "checking"
			await move.refreshPreview()
			try await check("moveMoney.to", "Choose a different account to move the money to.", move)
			move.toID = "brokerage"
			move.typeAmount("20.00")
			await move.refreshPreview()
			try await check("purpose.answer", "Choose what this money is for.", move)
			move.purpose.answer = .other
			try await check("purpose.envelope", BillWords.chooseEnvelope, move)

			let (_, pay) = try await InterestScreens.moveCountedTwice()
			pay.interest.type("5.00")
			pay.interestCategoryID = nil
			await pay.refreshPreview()
			try await check("moveMoney.interestEnvelope", "Choose an envelope for the interest.", pay)
			let menu = try #require(try await Drawn(MoveMoneySheet(model: pay)).element("moveMoney.interestEnvelope"))
			#expect(Press.spoken(in: menu).contains(EnvelopeWords.choose), "\(Press.spoken(in: menu))")
			(pay.interestCategoryID, pay.principalCategoryID) = ("interest", nil)
			try await check("moveMoney.principalEnvelope", "Choose an envelope for the principal.", pay)
			pay.principalCategoryID = "interest"
			pay.showsEscrowAndFees = true
			pay.escrow.type("5.00")
			pay.escrowCategoryID = nil
			await pay.refreshPreview()
			try await check("moveMoney.escrowEnvelope", "Choose an envelope for the escrow.", pay)
		}
	}

	/// The envelope's row comes with the answer, so the answer is asked for first.
	@Test func moneyComingIn() async throws {
		try await InterestScreens.on {
			let move = MoveMoneyModel(workspace: try await InterestScreens.workspace(.plain), fromID: "brokerage")
			await move.load()
			move.toID = "checking"
			move.typeAmount("20.00")
			await move.refreshPreview()
			try #require(move.purpose.incoming && move.purpose.answer == nil)
			try await expect("purpose.answer", "Choose where this money is from.", move.canSave, move.linesToRead, save: "moveMoney.save", in: MoveMoneySheet(model: move))
			#expect(try await Drawn(MoveMoneySheet(model: move)).elementNow("purpose.envelope") == nil)
			move.purpose.answer = .other
			try await expect("purpose.envelope", BillWords.chooseEnvelope, move.canSave, move.linesToRead, save: "moveMoney.save", in: MoveMoneySheet(model: move))
		}
	}

	/// Which amount is wrong is said under it, and only while its row is there.
	@Test func aFeeThatWentWithItsRow() async throws {
		try await withAllFeaturesBudget { workspace in
			let load = CardMoneyModel(workspace: workspace, card: try await Self.giftCard(in: workspace), action: .load)
			await load.load()
			load.amount.type("20.00")
			(load.source.kind, load.source.paidFromID) = (.bought, J.checking)
			load.source.fee.type("4+")
			_ = await load.source.fee.commit()
			(load.source.kind, load.source.refundEnvelopeID) = (.refund, nil)
			try await expect("cardMoney.refundEnvelope", BillWords.chooseEnvelope, load.canSave, load.linesToRead, save: "cardMoney.save", in: CardMoneySheet(model: load))
			#expect(await !load.save(having: load.linesToRead) && load.problem == nil)
		}
	}

	@Test func aReportsName() async throws {
		let workspace = try await InterestScreens.workspace(.plain), reports = CustomReportsModel(workspace: workspace)
		await reports.startNew()
		reports.draft?.settings.name = "  "
		let drawn = Drawn(ReportEditor(model: reports))
		let save = try #require(try await drawn.element("editor.save"))
		#expect(Press.isEnabled(save) && drawn.now("editor.missing") == nil)
		drawn.press(save)
		let line = try #require(try await drawn.element("editor.missing"))
		#expect(Press.spoken(in: line).joined().contains("Enter a name for the report."))
		#expect(reports.isCreating && reports.draft != nil, "nothing is saved")

		let name = try #require(drawn.fields("  ").first)
		try await drawn.type("Groceries by month", in: name)
		#expect(drawn.now("editor.missing") == nil)
	}

	@Test func sharingAnEnvelopesMoney() async throws {
		try await InterestScreens.on {
			let screen = BudgetScreenModel(workspace: try await InterestScreens.workspace(.plain), month: StubBudget.month)
			await screen.load()
			let split = screen.closer(for: "hobbies", name: "Hobbies")
			@MainActor func check(_ row: String?, _ says: String, _ location: SourceLocation = #_sourceLocation) async throws {
				await split.refresh()
				try await expect(row, says, split.canSave, split.linesToRead, save: "split.confirm", in: BudgetSplit(split), location)
			}
			await split.open()
			#expect(split.canSave)
			split.addRow()
			try await check("split.place.1", BillWords.chooseEnvelope)
			split.setPlace(BudgetPlace(categoryId: "groceries"), for: split.rows[1].id)
			try await check(Drawn.amount, "Enter an amount.")
			split.rows[1].field?.type("0")
			try await check(Drawn.amount, WalletFormWords.amountNeeded)
			split.rows[1].field?.type("9000.00")
			try await check(nil, "they come to more")
		}
	}

	/// What's typed can be all that changed, and a draft never has text that can't be read.
	@Test func anEditorsTypedAmount() async throws {
		let workspace = try await InterestScreens.workspace(.plain), dashboard = DashboardModel(workspace: workspace)
		await dashboard.load()
		var card = try #require(dashboard.sheets.flatMap(\.cards).first { $0.kind == .summary })
		card.config.conditions = [RuleCondition(field: .amount, op: .is, value: .amount(amount: 5_000))]
		let editor = CardEditorModel(workspace: workspace, card: card, kind: .summary)
		await editor.load()
		let drawn = Drawn(CardEditor(model: editor, reports: []) { _ in true })
		let isOn = { Press.isEnabled(try #require(try await drawn.element("editor.save"))) }
		#expect(try await !isOn() && !editor.hasChanges, "nothing has changed")
		let field = try #require(try await drawn.element(Drawn.amount) as? NSTextField)
		func type(_ text: String) async throws {
			field.stringValue = text
			field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
			try await Task.sleep(for: .milliseconds(300))
		}
		try await type("100+")
		#expect(try await isOn() && !editor.hasChanges, "a press says it can't be read")
		try await type("50.00")
		#expect(try await !isOn() && !editor.hasChanges)
	}

	/// Without the envelopes there's nothing to answer with, so the sheet says so where the question goes.
	@Test func markingAsMoveMoneyWithoutTheEnvelopes() async throws {
		try await withAllFeaturesBudget { workspace in
			let filter = RegisterFilter(search: nil, status: nil, from: nil, to: nil, categoryId: nil, payeeId: nil, uncategorized: false)
			let rows = try #require(await workspace.report {
				try await $0.register(.all, filter: filter, sort: RegisterSort(key: .date, ascending: false), offset: 0, limit: 2)
			}).rows
			try #require(rows.count == 2)
			let question = TransferQuestion(outsideAccountId: rows[0].accountId, outsideName: "Brokerage", incoming: true, answer: nil, categoryId: nil, incomeOffered: true, leaves: nil, borrowed: false)
			let model = LinkMoneyModel(workspace: workspace, from: rows[0], to: rows[1], question: question)
			workspace.sampleReadFailure = .Storage(message: "disk")
			let drawn = Drawn(LinkMoneySheet(model: model))
			#expect(try await drawn.element("linkMoney.failure") != nil)
			#expect(Press.element("purpose.answer", in: drawn.host) == nil && workspace.alert == nil)

			workspace.sampleReadFailure = nil
			await model.load()
			#expect(try await drawn.element("purpose.answer") != nil)
			#expect(Press.element("linkMoney.failure", in: drawn.host) == nil)
		}
	}

	@Test func aTagColorNobodyCanRead() async throws {
		try await withAllFeaturesBudget { workspace in
			let tag = try #require(workspace.tagDirectory.tags.first).name
			let model = TagColorModel(workspace: workspace, tag: tag)
			var isClosed = false
			let drawn = Drawn(TagColorPicker(model: model) { isClosed = true })
			#expect(try await drawn.element("tagColor.hex") != nil)
			#expect(Press.element("tagColor.problem", in: drawn.host) == nil)
			model.hex = "#12"
			#expect(await !model.save(model.hex) && !isClosed)
			let problem = try #require(try await drawn.element("tagColor.problem"))
			#expect(Press.spoken(in: problem).joined().contains("A tag color is #RRGGBB, such as #23169C."))
		}
	}

	@Test func markingABillPaid() async throws {
		try await InterestScreens.on {
			let (bills, pay) = try await InterestScreens.billCountedTwice()
			let line = try #require(pay.lines.first { $0.value.part == .interest }), field = try #require(line.field)
			let sheet = { BillPaySheet(pay: pay, model: bills) }
			field.type("0")
			await pay.refresh()
			try #require(pay.canSave && pay.countedTwice.isEmpty)
			field.type("")
			try await expect("bill.car.pay.line.\(line.id)", "Enter an amount.", pay.canSave, pay.linesToRead, save: "bill.car.pay.confirm", in: sheet())
			field.type("11+")
			await pay.refresh()
			#expect(!pay.canSave && !pay.isCurrent)
			let confirm = try #require(try await Drawn(sheet()).element("bill.car.pay.confirm"))
			#expect(Press.isEnabled(confirm), "a press says it can't be read")
		}
	}
}
