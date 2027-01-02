import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Numbers, PINs and the card password over the real core. Every number here is made up.
@MainActor
struct RealCoreCardSecretsTests {
	private static let today = "2026-11-15"
	private static let password = "paper lantern owls"
	private static let number = "6006000011112222"

	private func with(_ body: (RealBudget, CardSecrets) async throws -> Void) async throws {
		try await AppClock.$override.withValue(AppClock(day: Self.today)) {
			try await RealBudget.with { budget in try await body(budget, budget.workspace.cardSecrets) }
		}
	}

	private func form(_ budget: RealBudget, _ purpose: CardFormModel.Purpose = .add, name: String = "Corner Coffee") async -> CardFormModel {
		let form = CardFormModel(workspace: budget.workspace, purpose: purpose) { _, _ in "coffee" }
		await form.load()
		if form.isNew { form.name = name }
		return form
	}

	/// Waits for the dialog something else is about to open.
	private func dialog(_ wanted: CardSecrets.Dialog, in secrets: CardSecrets) async throws {
		for _ in 0..<500 where secrets.dialog != wanted { try await Task.sleep(for: .milliseconds(10)) }
		try #require(secrets.dialog == wanted)
	}

	private func addCard(_ name: String = "Corner Coffee", to budget: RealBudget, _ secrets: CardSecrets) async throws -> WalletCard {
		let form = await form(budget, name: name)
		form.number.text = Self.number
		form.pin.text = "4417"
		let saving = Task { await form.save() }
		if !secrets.isUnlocked {
			try await dialog(secrets.hasPassword ? .enter : .set, in: secrets)
			if secrets.hasPassword { await secrets.enter(Self.password) } else { await secrets.set(Self.password) }
		}
		try #require(await saving.value == name, "\(form.problem ?? "")")
		return try #require(budget.workspace.cards.cards.first { $0.name == name })
	}

	@Test func theFirstNumberAsksForAPasswordAndIsOneUndoStep() async throws {
		try await with { budget, secrets in
			let card = try await addCard(to: budget, secrets)
			#expect(secrets.isUnlocked && secrets.has(.number, on: card.id) && secrets.has(.pin, on: card.id) && secrets.cardCount == 1)
			#expect(secrets.shown(.number, on: card.id) == nil)
			await secrets.show(.number, on: card.id)
			#expect(secrets.shown(.number, on: card.id) == Self.number && secrets.shown(.pin, on: card.id) == nil)
			await budget.workspace.undo()
			#expect(budget.workspace.cards.card(card.id) == nil && !secrets.has(.number, on: card.id))
			#expect(secrets.shown(.number, on: card.id) == nil, "digits don't outlive the card")
		}
	}

	/// GC-7.3: kept unless the person asks, and one undo brings the card and both back.
	@Test func puttingACardAwayErasesItsNumberOnlyWhenAsked() async throws {
		try await with { budget, secrets in
			let wallet = WalletModel(workspace: budget.workspace)
			let card = try await addCard(to: budget, secrets)
			#expect(wallet.erasedWhenPutAway(card) == nil, "a card with no rows is deleted, and its number goes with it")
			#expect(!wallet.asksToPutAway(card))
			#expect(await wallet.putAway(card))
			#expect(budget.workspace.cards.card(card.id) == nil && !secrets.has(.number, on: card.id) && !secrets.has(.pin, on: card.id))
			await budget.workspace.undo()
			#expect(budget.workspace.cards.card(card.id) != nil && secrets.has(.number, on: card.id) && secrets.has(.pin, on: card.id), "one undo brings back the card, its number and its PIN")
			for (amount, seen) in [(500, 0), (0, 500)] as [(Int64, Int64)] {
				try #require(await budget.workspace.perform(.wallet(
					command: .updateBalance(cardId: card.id, rowId: UUID().uuidString.lowercased(), says: amount, seen: seen, categoryId: nil), today: Self.today
				)), "\(String(describing: budget.workspace.alert))")
			}
			let used = try #require(budget.workspace.cards.card(card.id))
			#expect(wallet.asksToPutAway(used), "its rows stay, so this puts it away")
			#expect(wallet.erasedWhenPutAway(used) == WalletFormWords.alsoErase(number: true, pin: true) && !wallet.erasesDetails)
			#expect(await wallet.putAway(used))
			#expect(secrets.has(.number, on: card.id) && secrets.has(.pin, on: card.id))
			await budget.workspace.undo()

			wallet.erasesDetails = true
			#expect(await wallet.putAway(used))
			#expect(budget.workspace.cards.card(card.id)?.putAway != nil && !secrets.has(.number, on: card.id) && !secrets.has(.pin, on: card.id))
			await budget.workspace.undo()
			#expect(budget.workspace.cards.card(card.id)?.putAway == nil && secrets.has(.number, on: card.id) && secrets.has(.pin, on: card.id))
		}
	}

	@Test func closingThePasswordDialogKeepsWhatWasTypedAndSavesNothing() async throws {
		try await with { budget, secrets in
			let form = await form(budget)
			form.number.text = Self.number
			let saving = Task { await form.save() }
			try await dialog(.set, in: secrets)
			secrets.close()
			#expect(await saving.value == nil)
			#expect(form.number.text == Self.number && form.canSave)
			#expect(budget.workspace.cards.cards.allSatisfy { $0.name != "Corner Coffee" } && !secrets.hasPassword)
		}
	}

	@Test func lockingHidesEverythingAndShowingAsksAgain() async throws {
		try await with { budget, secrets in
			let card = try await addCard(to: budget, secrets)
			await secrets.show(.number, on: card.id)
			await secrets.lock()
			#expect(!secrets.isUnlocked && secrets.shown(.number, on: card.id) == nil)

			let showing = Task { await secrets.show(.number, on: card.id) }
			try await dialog(.enter, in: secrets)
			await secrets.enter("not the password")
			#expect(secrets.dialog == .enter && secrets.problem == .init(text: WalletFormWords.wrongPassword, offersErase: false, isAboutCurrent: true))
			await secrets.enter(Self.password)
			await showing.value
			#expect(secrets.dialog == nil && secrets.shown(.number, on: card.id) == Self.number)
			secrets.hide(cardID: card.id)
			#expect(secrets.shown(.number, on: card.id) == nil && secrets.isUnlocked)
			#expect(await secrets.read(.pin, on: card.id) == "4417", "copying shows nothing")
			#expect(secrets.shown(.pin, on: card.id) == nil)
		}
	}

	@Test func editingReplacesOneAndErasesTheOther() async throws {
		try await with { budget, secrets in
			let card = try await addCard(to: budget, secrets)
			let edit = await form(budget, .edit(card))
			#expect(edit.number.isSaved && !edit.number.showsField && edit.number.text.isEmpty)
			edit.number.replace()
			edit.number.text = "6006000033334444"
			edit.pin.erase()
			try #require(await edit.save() != nil, "\(edit.problem ?? "")")
			#expect(await secrets.read(.number, on: card.id) == "6006000033334444")
			#expect(!secrets.has(.pin, on: card.id))
			await budget.workspace.undo()
			#expect(await secrets.read(.number, on: card.id) == Self.number)
			#expect(await secrets.read(.pin, on: card.id) == "4417")

			await secrets.lock()
			let rename = await form(budget, .edit(card))
			rename.name = "Corner Coffee Roasters"
			#expect(await rename.save() != nil, "nothing about the card but its numbers needs the password")
			#expect(!secrets.isUnlocked)
			let erase = await form(budget, .edit(try #require(budget.workspace.cards.card(card.id))))
			erase.pin.erase()
			#expect(await erase.save() != nil, "erasing one doesn't either")
			#expect(!secrets.has(.pin, on: card.id) && secrets.has(.number, on: card.id))
		}
	}

	@Test func onlyEraseLosesASavedNumber() async throws {
		try await with { budget, secrets in
			let card = try await addCard(to: budget, secrets)
			let blank = await form(budget, .edit(card))
			blank.name = "Corner Coffee Roasters"
			blank.number.replace()
			blank.pin.replace()
			blank.pin.text = "  "
			try #require(await blank.save() != nil, "\(blank.problem ?? "")")
			#expect(await secrets.read(.number, on: card.id) == Self.number, "Replace with nothing typed keeps the old one")
			#expect(await secrets.read(.pin, on: card.id) == "4417")

			let kept = await form(budget, .edit(try #require(budget.workspace.cards.card(card.id))))
			let untouched = (kept.number, kept.pin)
			kept.number.replace()
			kept.number.text = "6006"
			kept.pin.erase()
			#expect(kept.number.showsField && !kept.pin.showsField, "one can be typed over, and the other is about to go")
			kept.number.keep()
			kept.pin.keep()
			#expect((kept.number, kept.pin) == untouched, "the form has no edits left")
			try #require(await kept.save() != nil)
			#expect(await secrets.read(.number, on: card.id) == Self.number)
			#expect(await secrets.read(.pin, on: card.id) == "4417")

			let erased = await form(budget, .edit(try #require(budget.workspace.cards.card(card.id))))
			erased.number.erase()
			#expect(await secrets.read(.number, on: card.id) == Self.number, "nothing is erased before Save")
			try #require(await erased.save() != nil)
			#expect(!secrets.has(.number, on: card.id))
			await budget.workspace.undo()
			#expect(await secrets.read(.number, on: card.id) == Self.number, "Undo brings it back")
		}
	}

	@Test func changingThePasswordNeedsTheOldOne() async throws {
		try await with { budget, secrets in
			let card = try await addCard(to: budget, secrets)
			secrets.changePassword()
			#expect(await secrets.change(from: "not the password", to: "violet harbor moths") == false)
			#expect(secrets.problem?.text == WalletFormWords.wrongPassword)
			secrets.isRetyping(current: false)
			#expect(secrets.problem != nil, "typing the new one says nothing about the old one")
			secrets.isRetyping(current: true)
			#expect(secrets.problem == nil)
			#expect(await secrets.change(from: Self.password, to: "short") == false)
			#expect(secrets.problem?.text == WalletFormWords.tooShort)
			secrets.isRetyping(current: true)
			#expect(secrets.problem != nil)
			secrets.isRetyping(current: false)
			#expect(secrets.problem == nil, "a longer password isn't called too short")
			#expect(await secrets.change(from: Self.password, to: "violet harbor moths"))
			#expect(secrets.dialog == nil)
			await secrets.lock()
			let reading = Task { await secrets.read(.number, on: card.id) }
			try await dialog(.enter, in: secrets)
			await secrets.enter("violet harbor moths")
			#expect(await reading.value == Self.number)
		}
	}

	@Test func forgettingItLosesTheNumbersAndNothingElse() async throws {
		try await with { budget, secrets in
			let card = try await addCard(to: budget, secrets)
			await secrets.lock()
			let showing = Task { await secrets.show(.number, on: card.id) }
			try await dialog(.enter, in: secrets)
			await secrets.eraseAll()
			await showing.value
			#expect(!secrets.hasPassword && secrets.cardCount == 0 && secrets.dialog == nil)
			#expect(budget.workspace.cards.card(card.id) == card)

			_ = try await addCard("Harbor Books", to: budget, secrets)
			await secrets.lock()
			let form = await form(budget, .edit(card))
			form.pin.text = "0077"
			let saving = Task { await form.save() }
			try await dialog(.enter, in: secrets)
			await secrets.eraseAll()
			try await dialog(.set, in: secrets)
			await secrets.set("violet harbor moths")
			#expect(await saving.value != nil, "a number waiting to be saved gets a new password")
			#expect(await secrets.read(.pin, on: card.id) == "0077")
		}
	}

	@Test func closingTheBudgetLetsGoOfEverything() async throws {
		try await with { budget, secrets in
			let card = try await addCard(to: budget, secrets)
			await secrets.show(.number, on: card.id)
			await secrets.lock()
			let reading = Task { await secrets.read(.number, on: card.id) }
			try await dialog(.enter, in: secrets)
			await budget.workspace.closeBudget()
			#expect(await reading.value == nil)
			#expect(secrets.dialog == nil && secrets.shown(.number, on: card.id) == nil && !secrets.hasPassword)
		}
	}

	@Test func digitsAreGroupedForTheEyeAndSpelledForVoiceOver() {
		#expect(CardSecrets.grouped("6006000011112222") == "6006 0000 1111 2222")
		#expect(CardSecrets.grouped("6006-0000-1111-222") == "6006 0000 1111 222")
		#expect(CardSecrets.grouped("4417") == "4417" && CardSecrets.grouped("GIFT-4417-XY") == "GIFT-4417-XY")
		#expect(CardSecrets.spelled("4417") == "4 4 1 7")
	}
}

/// The five minutes ending over a core that can't say so.
@MainActor
struct CardSecretsTimerTests {
	enum Trouble: CaseIterable { case failing, busy }

	private final class Session: BudgetSession, @unchecked Sendable {
		let canExport = false
		let trouble: Trouble
		/// Reads of the lock that answer before the trouble starts.
		@Guarded var answers = Int.max
		@Guarded var isAsked = false
		@Guarded var held: CheckedContinuation<Void, Never>?
		init(_ trouble: Trouble) { self.trouble = trouble }

		func cardDetails() async throws -> CardDetails {
			if answers == 0 {
				if trouble == .failing {
					isAsked = true
					throw FfiError.Io(message: "The disk is full.")
				}
				await withCheckedContinuation {
					held = $0
					isAsked = true
				}
			}
			let isLast = answers == 1
			answers = max(answers - 1, 0)
			let locksAt = Date.now.timeIntervalSince1970 + (isLast ? 0 : 300)
			return CardDetails(hasPassword: true, unlocked: true, locksAt: Int64(locksAt * 1_000), saved: [SavedCardDetail(cardId: "card", field: .number)])
		}
		@Guarded var holdsNumber = false
		func cardDetail(_ cardID: String, field: CardDetailField) async throws -> String {
			if holdsNumber { await withCheckedContinuation { held = $0 } }
			return "6006000011112222"
		}
		func overview() async throws -> BudgetOverview {
			BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
		}
		func undo() async throws {}
		func redo() async throws {}
		func maintain() async throws {}
		func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
		func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
		func close() async {}
		func perform(_ command: Command) async throws {}
	}

	private struct Library: BudgetLibrary {
		let session: Session
		func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
		func open(document: URL) async throws -> any BudgetSession { session }
		func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
		func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
		func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
	}

	private func secrets(_ session: Session) async -> (WorkspaceModel, CardSecrets) {
		let workspace = WorkspaceModel(library: Library(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return (workspace, workspace.cardSecrets)
	}

	/// The core still says they're open, as it does when the lock hasn't reached it.
	@Test func aNumberReadAcrossALockStaysHidden() async throws {
		let session = Session(.busy)
		let (workspace, secrets) = await secrets(session)
		session.holdsNumber = true
		let showing = Task { await secrets.show(.number, on: "card") }
		let copying = { await secrets.read(.number, on: "card") }
		for _ in 0..<1_000 where session.held == nil { try await Task.sleep(for: .milliseconds(10)) }
		let held = try #require(session.held)
		await secrets.lock()
		held.resume()
		await showing.value
		#expect(secrets.shown(.number, on: "card") == nil)
		session.holdsNumber = false
		#expect(await copying() != nil && workspace.session != nil, "one asked for after that is read")
	}

	@Test(arguments: Trouble.allCases)
	func digitsGoWhenTheTimeIsUpEvenIfTheCoreCannotAnswer(_ trouble: Trouble) async throws {
		let session = Session(trouble)
		let (workspace, secrets) = await secrets(session)
		defer { withExtendedLifetime(workspace) {} }
		await secrets.show(.number, on: "card")
		try #require(secrets.shown(.number, on: "card") != nil)

		session.answers = 1
		await secrets.refresh()
		for _ in 0..<1_000 where !session.isAsked { try await Task.sleep(for: .milliseconds(10)) }
		#expect(session.isAsked && secrets.shown(.number, on: "card") == nil && !secrets.isUnlocked)
		if trouble == .busy { try #require(session.held).resume() }
	}
}
