import AppKit
import Testing
import VeritasCore
@testable import VeritasKit

/// Add a card and Edit Card over the real core on fixtures/synthetic/all-features.
@MainActor
struct RealCoreCardFormTests {
	private static let today = "2026-11-15"
	private static let unlabeledCredit = "2cf26d00-3bc3-4cd9-a05c-5d9552dd0e63"
	private static let brokerage = "3128ef6e-0073-4914-b33a-9808cc093fa4"
	private static let carLoan = "87979271-7007-41a8-a77e-7bce6f3e2da1"

	private func with(_ body: (RealBudget) async throws -> Void) async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.today)) { try await RealBudget.with { try await body($0) } }
	}

	private func form(_ budget: RealBudget, _ purpose: CardFormModel.Purpose = .add, kind: CardKind = .gift) async -> CardFormModel {
		let form = CardFormModel(workspace: budget.workspace, purpose: purpose, kind: kind) { kind, used in
			["\(kind)-a", "\(kind)-b"].first { !used.contains($0) } ?? "\(kind)-a"
		}
		await form.load()
		return form
	}

	private func card(_ name: String, in budget: RealBudget) throws -> WalletCard {
		try #require(budget.workspace.cards.cards.first { $0.name == name }, "\(budget.workspace.cards.cards.map(\.name))")
	}

	private func available(_ envelope: String, in budget: RealBudget) async throws -> Int64 {
		let month = try #require(await budget.workspace.budgetMonth(AllFeatures.november))
		return try month.row(envelope).available
	}

	private func toBudget(_ budget: RealBudget) async throws -> Int64 {
		try #require(await budget.workspace.budgetMonth(AllFeatures.november)).toBudget
	}

	private func addGift(_ name: String, _ amount: String, to budget: RealBudget) async throws -> WalletCard {
		let form = await form(budget)
		form.name = name
		form.balance.type(amount)
		try #require(await form.save() == name, "\(form.problem ?? "")")
		return try card(name, in: budget)
	}

	@Test func aGiftCardNeedsOnlyANameAndABalance() async throws {
		try await with { budget in
			let before = try await toBudget(budget)
			let added = try await addGift("Corner Coffee", "24.50", to: budget)
			#expect(added.account?.balance == 2_450 && added.design == "gift-a" && added.followsPurchases)
			let envelope = try #require(added.envelopeId)
			#expect(try await available(envelope, in: budget) == 2_450)
			#expect(try await toBudget(budget) == before, "money already on a card is set aside, so To Budget can't spend it")
			#expect(await form(budget).look.design == "gift-b", "the next card starts with a design no other card has")
			await budget.workspace.undo()
			#expect(budget.workspace.cards.cards.allSatisfy { $0.id != added.id }, "one undo takes it all back")
		}
	}

	@Test func savingTwiceAddsOneCard() async throws {
		try await with { budget in
			let form = await form(budget)
			form.name = "Corner Coffee"
			form.balance.type("5")
			async let first = form.save()
			async let second = form.save()
			let saved = await [first, second].compactMap(\.self)
			#expect(saved == ["Corner Coffee"])
			#expect(await form.save() == nil)
			#expect(budget.workspace.cards.cards.filter { $0.name == "Corner Coffee" }.count == 1)
		}
	}

	@Test func aCardNeedsANameBeforeItCanBeAdded() async throws {
		try await with { budget in
			for kind in [CardKind.gift, .transit] {
				let form = await form(budget)
				form.choose(kind)
				#expect(!form.canSave)
				form.name = "  "
				#expect(!form.canSave)
				form.name = "Corner Coffee"
				#expect(form.canSave, "a card can start with nothing on it")
			}
		}
	}

	/// Only credit and debit pictures leave in an export (EXP-6.3), and only they say so.
	@Test func eachKindSaysWhereItsPictureGoes() {
		#expect([CardKind.gift, .transit].map(WalletFormWords.pictureNote) == [WalletFormWords.pictureStaysHere, WalletFormWords.pictureStaysHere])
		#expect([CardKind.credit, .debit].map(WalletFormWords.pictureNote) == [WalletFormWords.pictureGoesAlong, WalletFormWords.pictureGoesAlong])
	}

	@Test func aBoughtCardSaysWhereItsBudgetComesFromAndWhatItCost() async throws {
		try await with { budget in
			let form = await form(budget)
			form.name = "Harbor Market"
			form.balance.type("50")
			form.source.kind = .bought
			#expect(!form.canSave, "nothing says which account paid")
			form.source.paidFromID = AllFeatures.checking
			form.source.chosenBudget = BudgetPlace(categoryId: AllFeatures.groceries)
			form.source.fee.type("4.95")
			#expect(!form.canSave, "the fee has no envelope")
			form.source.feeEnvelopeID = AllFeatures.diningOut
			let groceries = try await available(AllFeatures.groceries, in: budget)
			let dining = try await available(AllFeatures.diningOut, in: budget)
			try #require(await form.save() != nil, "\(form.problem ?? "")")
			#expect(try card("Harbor Market", in: budget).account?.balance == 5_000)
			#expect(try await available(AllFeatures.groceries, in: budget) == groceries - 5_000)
			#expect(try await available(AllFeatures.diningOut, in: budget) == dining - 495)
		}
	}

	@Test func aBoughtCardARuleWouldLeaveEmptyIsntAdded() async throws {
		try await with { budget in
			let onChecking = RuleCondition(field: .account, op: .is, value: .id(id: AllFeatures.checking))
			let deletes = RuleAction(op: .deleteTransaction, field: nil, value: .nothing, splitIndex: 0)
			try #require(await budget.workspace.perform(.createRule(draft: RuleDraft(stage: .post, conditionsOp: .and, conditions: [onChecking], actions: [deletes]))))
			let form = await form(budget)
			form.name = "Harbor Market"
			form.balance.type("50")
			form.source.kind = .bought
			form.source.paidFromID = AllFeatures.checking
			form.source.chosenBudget = BudgetPlace(categoryId: AllFeatures.groceries)
			#expect(await form.save() == nil)
			#expect(form.problem?.contains("rules deletes") == true, "\(form.problem ?? "")")
			#expect(budget.workspace.cards.cards.allSatisfy { $0.name != "Harbor Market" })
		}
	}

	/// WAL-1.4: an account nobody has called a credit card is still offered.
	@Test func aCreditAccountWithNoLabelCanBePicked() async throws {
		try await with { budget in
			let label = try await #require(budget.workspace.report { try await $0.accountType(Self.unlabeledCredit, today: Self.today) }).label
			try #require(label == nil)
			let form = await form(budget, kind: .credit)
			let account = try #require(form.accounts.first { $0.id == Self.unlabeledCredit })
			#expect(account.refusal == nil)
			form.choose(account: account)
			#expect(form.name == account.name)
			form.typeLastFour("4417")
			try #require(await form.save() != nil, "\(form.problem ?? "")")
			let added = try #require(budget.workspace.cards.cards.first { $0.kind == .credit && $0.print.lastFour == "4417" })
			#expect(added.account?.id == Self.unlabeledCredit)
		}
	}

	@Test func anAccountThatCantBePickedSaysWhatToChangeAndThenCanBe() async throws {
		try await with { budget in
			let form = await form(budget, kind: .credit)
			let checking = try #require(form.accounts.first { $0.id == AllFeatures.checking })
			#expect(checking.refusal == WalletFormWords.creditHoldsMoney)
			form.choose(account: checking)
			#expect(form.accountID == nil)
			#expect(form.accounts.first { $0.id == Self.carLoan }?.refusal == WalletFormWords.creditLoanDetails)
			#expect(form.accounts.first { $0.id == Self.brokerage }?.refusal == WalletFormWords.creditOffBudget)
			#expect(form.accounts.firstIndex { $0.refusal != nil } == form.accounts.count { $0.refusal == nil }, "the ones to pick come first")

			try #require(await budget.workspace.perform(.setAccountType(accountId: AllFeatures.checking, label: "credit_card")), "\(String(describing: budget.workspace.alert))")
			await form.load()
			#expect(form.accounts.first { $0.id == AllFeatures.checking }?.refusal == nil)

			let debit = await self.form(budget, kind: .debit)
			#expect(debit.accounts.first { $0.id == AllFeatures.checking }?.refusal == WalletFormWords.hasOtherKind(.credit), "calling it a credit card put one in the Wallet")
			#expect(debit.accounts.first { $0.id == Self.carLoan }?.refusal == WalletFormWords.debitLoanDetails)
		}
	}

	@Test func aSecondCardOnAnAccountSaysTheyShareItAndTheOtherKindIsRefused() async throws {
		try await with { budget in
			let first = await form(budget, kind: .debit)
			first.choose(account: try #require(first.accounts.first { $0.id == AllFeatures.checking }))
			#expect(first.sharedAccount == nil)
			try #require(await first.save() != nil, "\(first.problem ?? "")")
			let second = await form(budget, kind: .debit)
			second.choose(account: try #require(second.accounts.first { $0.id == AllFeatures.checking }))
			#expect(second.sharedAccount == second.accounts.first { $0.id == AllFeatures.checking }?.name)
			let credit = await form(budget, kind: .credit)
			#expect(credit.accounts.first { $0.id == AllFeatures.checking }?.refusal == WalletFormWords.hasOtherKind(.debit))
		}
	}

	/// WAL-1.4: a new credit card account comes with a card. The form gives that one its name and
	/// design, so one new account is one card.
	@Test func anAccountMadeFromTheFormHasOneCard() async throws {
		try await with { budget in
			for (kind, made) in [(CardKind.credit, NewAccountKind.creditCard), (.debit, .checking)] {
				let form = await form(budget, kind: kind)
				let account = NewAccount(name: "Harbor \(kind)", kind: made, startingBalance: 4_200, loan: nil)
				try #require(await budget.workspace.perform(.createAccount(account: account)))
				await form.pickNewAccount()
				#expect(form.name == "Harbor \(kind)" && form.sharedAccount == nil)
				form.name = "Household"
				form.typeLastFour("4417")
				#expect(form.previewWords.name == "Household" && form.previewWords.figure == "42.00")
				try #require(await form.save() != nil, "\(form.problem ?? "")")
				let cards = budget.workspace.cards.cards.filter { $0.account?.id == form.accountID }
				#expect(cards.map(\.name) == ["Household"] && cards.first?.print.lastFour == "4417")
			}
		}
	}

	@Test func theCardInTheFormReadsAsItWillInTheWallet() async throws {
		try await with { budget in
			let form = await form(budget)
			#expect(form.previewWords.name == WalletFormWords.namePlaceholder(.gift) && form.previewWords.figure == "0.00")
			form.name = "Corner Coffee"
			form.balance.type("24.50")
			await form.refreshBudget()
			#expect(form.previewWords.name == "Corner Coffee" && form.previewWords.figure == "24.50")
			form.choose(.transit)
			#expect(form.previewWords.figure == nil && form.previewWords.caption == WalletWords.countedWhenLoaded)
		}
	}

	@Test func aGiftCardsAccountIsNotListedForAnotherCard() async throws {
		try await with { budget in
			let gift = try await addGift("Corner Coffee", "5", to: budget)
			let account = try #require(gift.account?.id)
			for kind in [CardKind.credit, .debit] {
				#expect(await form(budget, kind: kind).accounts.allSatisfy { $0.id != account })
			}
		}
	}

	@Test func changingTheKindKeepsWhatWasTypedAndPicksADesignForIt() async throws {
		try await with { budget in
			let form = await form(budget)
			form.name = "Metro Card"
			form.choose(.transit)
			#expect(form.name == "Metro Card" && form.look.design == "transit-a")
			form.pick(CardLook(design: "harbor", colorway: 2, picture: nil))
			form.choose(.debit)
			#expect(form.look.design == "harbor", "a design someone picked stays")
			await form.load()
			form.name = ""
			form.choose(account: try #require(form.accounts.first { $0.refusal == nil }))
			form.choose(.gift)
			#expect(form.name.isEmpty, "a name taken from an account goes with the account")
		}
	}

	@Test func onlyFourDigitsAreEverKept() async throws {
		try await with { budget in
			let form = await form(budget, kind: .debit)
			form.typeLastFour("0000 1111 2222 3333")
			#expect(form.lastFour.isEmpty && form.refusedPaste)
			for typed in ["4", "44", "441", "4417", "44178"] { form.typeLastFour(typed) }
			#expect(form.lastFour == "4417" && !form.refusedPaste, "typing just stops")
		}
	}

	/// GC-2.4a: a card that pays brings its own budget, and a bank account has to say where it comes from.
	@Test func payingFromAnotherAccountAsksForTheBudgetAgain() async throws {
		try await with { budget in
			_ = try await addGift("Harbor Books", "90", to: budget)
			let payer = try #require(try card("Harbor Books", in: budget).account?.id)
			let form = await form(budget)
			form.name = "Corner Coffee"
			form.balance.type("10")
			form.source.kind = .bought
			form.source.paidFromID = payer
			await form.refreshBudget()
			#expect(!form.asksBudgetSource && form.source.suggestedBudget == nil && form.canSave)
			let asked = form.budgetKey
			form.source.paidFromID = AllFeatures.checking
			#expect(form.asksBudgetSource && form.budgetKey != asked)
			await form.refreshBudget()
			#expect(form.source.suggestedBudget != nil && form.canSave)
		}
	}

	@Test func editingKeepsThePictureAndSaysWhatAnotherEnvelopeMoves() async throws {
		try await with { budget in
			let gift = try await addGift("Corner Coffee", "24.50", to: budget)
			let picture = try jpeg()
			try #require(await budget.workspace.perform(.wallet(command: .changeDesign(cardId: gift.id, look: CardLook(design: gift.design, colorway: 0, picture: picture)), today: Self.today)))
			let kept = try #require(budget.workspace.cards.pictures[gift.id]?.data)

			let form = await form(budget, .edit(try card("Corner Coffee", in: budget)))
			await form.refreshBudget()
			#expect(form.envelopeChange == nil)
			form.name = "Corner Coffee Roasters"
			form.expiryKind = .month
			form.expires.year = 2028
			#expect(!form.canSave, "a year with no month isn't a date")
			form.expires.month = 3
			form.envelope = .existing(categoryId: AllFeatures.diningOut)
			await form.refreshBudget()
			let old = form.envelopeName(gift.envelopeId)
			#expect(form.envelopeChange == WalletFormWords.envelopeMoves("24.50", from: old, to: "Dining Out"))
			let before = try await available(AllFeatures.diningOut, in: budget)
			#expect(await form.save(having: LinesToRead()) == nil, "what it moves isn't on screen yet")
			#expect(try card("Corner Coffee", in: budget).envelopeId == gift.envelopeId)
			try #require(await form.save() != nil, "\(form.problem ?? "")")

			let after = try card("Corner Coffee Roasters", in: budget)
			#expect(after.id == gift.id && after.expiry == "2028-03" && after.envelopeId == AllFeatures.diningOut)
			#expect(budget.workspace.cards.pictures[gift.id]?.data == kept)
			#expect(try await available(AllFeatures.diningOut, in: budget) == before + 2_450)
		}
	}

	/// GC-2.8: a hidden envelope gives up what it holds, and with nothing in it the budget comes from To Budget.
	@Test(arguments: [true, false])
	func aHiddenEnvelopeIsNamedOnlyWhenTheBudgetComesFromIt(holdsMoney: Bool) async throws {
		try await with { budget in
			let gift = try await addGift("Corner Coffee", "24.50", to: budget)
			let old = try #require(gift.envelopeId)
			if !holdsMoney { try #require(await budget.workspace.perform(.setBudget(month: AllFeatures.november, categoryId: old, amount: 0))) }
			try #require(await budget.workspace.perform(.setCategoryHidden(categoryId: old, hidden: true)))
			#expect(try await available(old, in: budget) == (holdsMoney ? 2_450 : 0))

			let form = await form(budget, .edit(try card("Corner Coffee", in: budget)))
			#expect(form.hiddenEnvelope?.name == "Gift cards" && form.cardEnvelopeName == "Gift cards")
			form.envelope = .existing(categoryId: AllFeatures.diningOut)
			await form.refreshBudget()
			#expect(form.envelopeChange == WalletFormWords.envelopeMoves("24.50", from: holdsMoney ? "Gift cards" : "To Budget", to: "Dining Out"))

			let (dining, unbudgeted) = (try await available(AllFeatures.diningOut, in: budget), try await toBudget(budget))
			try #require(await form.save() != nil, "\(form.problem ?? "")")
			#expect(try await available(AllFeatures.diningOut, in: budget) == dining + 2_450)
			#expect(try await available(old, in: budget) == 0)
			#expect(try await toBudget(budget) == unbudgeted - (holdsMoney ? 0 : 2_450))
		}
	}

	/// What another envelope moves is read before it's saved, so a read that failed is tried again first.
	@Test func anEnvelopeWhoseMoveCouldNotBeReadIsNotSavedUnread() async throws {
		try await with { budget in
			let gift = try await addGift("Corner Coffee", "24.50", to: budget)
			let form = await form(budget, .edit(gift))
			form.envelope = .existing(categoryId: AllFeatures.diningOut)
			await form.refreshBudget()
			#expect(form.envelopeChange != nil)
			await budget.workspace.undo()
			form.envelope = .existing(categoryId: AllFeatures.groceries)
			await form.refreshBudget()
			#expect(form.envelopeChange == nil, "the card is gone, so the core can't say")
			budget.workspace.alert = nil
			await budget.workspace.redo()

			#expect(await form.save() == nil)
			let old = try #require(gift.envelopeId)
			#expect(try card("Corner Coffee", in: budget).envelopeId == old)
			#expect(form.envelopeChange == WalletFormWords.envelopeMoves("24.50", from: form.envelopeName(old), to: form.envelopeName(AllFeatures.groceries)))
			#expect(await form.save() != nil)
			#expect(try card("Corner Coffee", in: budget).envelopeId == AllFeatures.groceries)
		}
	}

	@Test func aSwitchSavesAfterAnotherEnvelopeCouldNotBeRead() async throws {
		try await with { budget in
			let add = await form(budget, kind: .transit)
			add.name = "Metro Card"
			add.count(.asYouRide)
			add.balance.type("12.75")
			add.envelope = .existing(categoryId: AllFeatures.diningOut)
			try #require(await add.save() != nil, "\(add.problem ?? "")")
			let form = await form(budget, .edit(try card("Metro Card", in: budget)))
			await budget.workspace.undo()
			form.envelope = .existing(categoryId: AllFeatures.groceries)
			await form.refreshBudget()
			budget.workspace.alert = nil
			await budget.workspace.redo()
			form.count(.whenLoaded)
			#expect(await form.save() != nil, "\(form.problem ?? "")")
			let counted = try card("Metro Card", in: budget)
			#expect(counted.account == nil)
		}
	}

	@Test func anAmountTheCoreRefusesIsSaidUnderItself() async throws {
		try await with { budget in
			let form = await form(budget)
			form.name = "Corner Coffee"
			form.source.kind = .bought
			form.source.paidFromID = AllFeatures.checking
			await form.refreshBudget()
			#expect(form.asksBudgetSource && form.canSave)
			#expect(await form.save() == nil)
			#expect(form.balanceRefusal == WalletFormWords.amountNeeded && form.feeRefusal == nil && form.generalProblem == nil)

			form.balance.type("25")
			#expect(form.balanceRefusal == nil, "typing again takes the note away")
			form.source.fee.type("-4")
			form.source.feeEnvelopeID = AllFeatures.diningOut
			await form.refreshBudget()
			#expect(await form.save() == nil)
			#expect(form.feeRefusal == WalletFormWords.amountNeeded && form.balanceRefusal == nil && form.generalProblem == nil)

			form.source.fee.type("4")
			#expect(form.feeRefusal == nil)
			await form.refreshBudget()
			#expect(await form.save() == "Corner Coffee", "\(form.problem ?? "")")
			let added = try card("Corner Coffee", in: budget)
			#expect(added.account?.balance == 2_500)
		}
	}

	@Test func aSwitchNamesTheCardsHiddenEnvelope() async throws {
		try await with { budget in
			let add = await form(budget, kind: .transit)
			add.name = "Metro Card"
			add.envelope = .existing(categoryId: AllFeatures.diningOut)
			try #require(await add.save() != nil, "\(add.problem ?? "")")
			try #require(await budget.workspace.perform(.setCategoryHidden(categoryId: AllFeatures.diningOut, hidden: true)))
			let form = await form(budget, .edit(try card("Metro Card", in: budget)))
			form.count(.asYouRide)
			form.balance.type("12.75")
			await form.refreshBudget()
			#expect(form.switchSummary == WalletFormWords.switchToRidingSummary("12.75", envelope: "Dining Out"))
		}
	}

	/// Exports leave out a gift or transit card's picture and keep a credit or debit card's.
	@Test(arguments: [(CardKind.gift, CardKind.credit), (.transit, .debit), (.debit, .gift), (.credit, .transit)])
	func aPictureStaysWithTheKindItWasPickedFor(from: CardKind, to: CardKind) async throws {
		try await with { budget in
			let form = await form(budget, kind: from)
			let picture = try jpeg()
			form.pick(CardLook(design: "harbor", colorway: 1, picture: picture))
			let alike: CardKind = switch from { case .gift: .transit; case .transit: .gift; case .credit: .debit; case .debit: .credit }
			form.choose(alike)
			#expect(form.look.picture == picture)
			form.choose(to)
			#expect(form.look == CardLook(design: "\(to)-a", colorway: 0, picture: nil))
			form.pick(CardLook(design: "harbor", colorway: 1, picture: nil))
			form.choose(from)
			#expect(form.look == CardLook(design: "harbor", colorway: 1, picture: nil), "a design is for any kind")
		}
	}

	@Test func changingOnlyTheDesignKeepsEverythingElse() async throws {
		try await with { budget in
			let gift = try await addGift("Corner Coffee", "24.50", to: budget)
			let wallet = WalletModel(workspace: budget.workspace)
			#expect(await wallet.changeDesign(of: gift, to: wallet.look(of: gift)) == false, "the same design writes nothing")
			#expect(await wallet.changeDesign(of: gift, to: CardLook(design: "harbor", colorway: 1, picture: nil)))
			var expected = gift
			expected.design = "harbor"
			expected.colorway = 1
			#expect(try card("Corner Coffee", in: budget) == expected)
			await budget.workspace.undo()
			#expect(try card("Corner Coffee", in: budget) == gift)
		}
	}

	/// A put-away card's name can be used again, and a refund can bring the old card back (GC-7.5).
	@Test func twoCardsWithOneNameAreToldApartWhereTheyAreListedAsPayees() async throws {
		try await with { budget in
			let old = try await addGift("Corner Coffee", "0", to: budget)
			let wallet = WalletModel(workspace: budget.workspace)
			let load = CardLoad(amount: 500, date: Self.today, source: .rewards(categoryId: nil), payee: nil, notes: nil)
			try #require(await budget.workspace.perform(.wallet(command: .addMoney(cardId: old.id, rowId: UUID().uuidString.lowercased(), load: load), today: Self.today)))
			try #require(await budget.workspace.perform(.wallet(command: .updateBalance(cardId: old.id, rowId: UUID().uuidString.lowercased(), says: 0, seen: 500, categoryId: nil), today: Self.today)))
			try #require(await wallet.putAway(try card("Corner Coffee", in: budget)))
			let new = try await addGift("Corner Coffee", "24.50", to: budget)
			try #require(await wallet.bringBack(old))

			let editor = TransactionEditorModel(workspace: budget.workspace, accountID: AllFeatures.checking)
			await editor.load()
			editor.typePayee("Corner")
			let both = editor.suggestions.filter { [old.account?.id, new.account?.id].contains($0.transferAccountId) }
			let format = budget.workspace.format
			let expected = [old.account?.id: format.currency(0), new.account?.id: format.currency(2_450)]
			#expect(both.count == 2)
			let names = await budget.workspace.budgetNames()
			for payee in both {
				let balance = try #require(expected[payee.transferAccountId])
				#expect(editor.balance(of: payee) == balance && names.payeeLabel(payee, receives: false).hasSuffix(balance))
			}
			let other = try #require(names.payees.first { $0.transferAccountId != nil && $0.name != "Corner Coffee" })
			#expect(editor.balance(of: other) == nil && names.payeeLabel(other, receives: false) == PayeeText(other, receives: false).label)
		}
	}

	@Test func aTransitCardSwitchesBothWaysAndSaysWhatEachWrites() async throws {
		try await with { budget in
			let add = await form(budget, kind: .transit)
			add.name = "Metro Card"
			add.envelope = .existing(categoryId: AllFeatures.diningOut)
			try #require(await add.save() != nil, "\(add.problem ?? "")")
			let counted = try card("Metro Card", in: budget)
			#expect(counted.account == nil && counted.envelopeId == AllFeatures.diningOut)

			let start = await form(budget, .edit(counted))
			start.name = "Half typed"
			start.count(.asYouRide)
			#expect(start.name == "Metro Card", "a switch saves nothing else")
			start.count(.whenLoaded)
			#expect(start.name == "Half typed", "switching back gives back what was typed")
			start.count(.asYouRide)
			await start.refreshBudget()
			#expect(start.switchSummary == WalletFormWords.switchToRidingEmpty)
			start.balance.type("12.75")
			await start.refreshBudget()
			#expect(start.switchSummary == WalletFormWords.switchToRidingSummary("12.75", envelope: "Dining Out"))
			let before = try #require(await budget.workspace.budgetMonth(AllFeatures.november)).row(AllFeatures.diningOut).spent
			try #require(await start.save() != nil, "\(start.problem ?? "")")
			let riding = try card("Metro Card", in: budget)
			#expect(riding.account?.balance == 1_275)
			#expect(try #require(await budget.workspace.budgetMonth(AllFeatures.november)).row(AllFeatures.diningOut).spent == before + 1_275)

			let stop = await form(budget, .edit(riding))
			stop.count(.whenLoaded)
			#expect(stop.switchSummary == WalletFormWords.switchToLoadingSummary("12.75", envelope: "Dining Out"))
			try #require(await stop.save() != nil, "\(stop.problem ?? "")")
			#expect(try card("Metro Card", in: budget).account == nil)
			#expect(try #require(await budget.workspace.budgetMonth(AllFeatures.november)).row(AllFeatures.diningOut).spent == before)
		}
	}

	@Test func makingAnAccountACardKeepsItsMoneyAndItsName() async throws {
		try await with { budget in
			let id = "278e3e4d-b445-4df6-ace8-baa01bfd1e0e"
			let name = try await #require(budget.workspace.report { try await $0.accounts() }).accounts.first { $0.id == id }.map(\.name) ?? ""
			let form = await form(budget, .makeCard(accountID: id, name: name))
			#expect(form.title == WalletFormWords.makeCardTitle(name, .gift) && form.envelopeCaption == WalletFormWords.setAsideExistingCaption)
			try #require(await form.save() == name, "\(form.problem ?? "")")
			let made = try card(name, in: budget)
			#expect(made.account?.id == id && made.account?.balance == 12_000)
		}
	}

	@Test func whatTheCoreRefusesIsSaidUnderTheFormAndCanBeFixed() async throws {
		try await with { budget in
			let form = await form(budget)
			form.name = "Gift 12345678"
			form.balance.type("5")
			#expect(await form.save() == nil)
			#expect(form.problem != nil && budget.workspace.alert == nil)
			form.name = "Gift"
			#expect(await form.save() == "Gift")
		}
	}

	private func jpeg() throws -> Data {
		let bitmap = try #require(NSBitmapImageRep(data: try png(width: 480, height: 304)))
		return try #require(bitmap.representation(using: .jpeg, properties: [:]))
	}
}
