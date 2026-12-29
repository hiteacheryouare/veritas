import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
@testable import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// The Wallet and a card's own page in the whole window, light and dark, at the smallest window and
/// a large one, into target/screenshots/wallet. Every card is invented.
@MainActor
@Suite(.serialized, .processGlobals)
struct WalletScreenshotTests {
	private static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/wallet")
		.standardizedFileURL
	private static let sizes = [("small", WorkspaceWindow.minimumSize), ("large", CGSize(width: 1440, height: 900))]
	private static let allSizes = sizes + [("medium", CGSize(width: 1280, height: 800))]
	private static let diningOut = "fffcd498-80e7-4984-b378-87cee6b5625c"
	private static let checking = "0a1c000f-c328-42b8-8966-a4be59a2504b"
	private static let password = "paper lantern owls"
	private static let long = "The Corner Coffee and Pastry Company of Upper Harbor Street"

	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	@Test func aFullWallet() async throws {
		try await withBudget { workspace in
			let coffee = try await addGiftCard("Corner Coffee", design: "coffee", holding: 3_000, in: workspace)
			try await buy(550, on: coffee, daysAgo: 8, in: workspace)
			try await buy(610, on: coffee, daysAgo: 2, in: workspace)
			_ = try await addGiftCard("Harbor Books", design: "books", holding: 7_500, expiry: Self.month(1), in: workspace)
			_ = try await addGiftCard("Night Market", design: "market", holding: 5_685, in: workspace)
			let spent = try await addGiftCard("Matinee Club", design: "movies", holding: 1_200, in: workspace)
			try await buy(1_200, on: spent, daysAgo: 5, in: workspace)
			try await perform(.putAway(cardId: spent), in: workspace)
			try #require(await workspace.perform(.createAccount(account: NewAccount(name: "Harbor Visa", kind: .creditCard, startingBalance: 69_653, loan: nil))))
			let credit = try #require(workspace.cards.cards.first { $0.kind == .credit }?.account?.id)
			try await addFace(.credit, "Second Card", design: "night-flight", on: credit, lastFour: "0142", expiry: Self.month(1), in: workspace)
			try await addFace(.debit, "Everyday Debit", design: "kingfisher", on: Self.checking, lastFour: "0077", in: workspace)
			try await add(.storedValue(kind: .transit, name: "Metro Card", load: load(2_360), envelope: .none, followsPurchases: false), design: "crossing", in: workspace)
			try await add(.counted(name: "Ferry Pass", envelope: .existing(categoryId: Self.diningOut)), design: "harbor", expiry: Self.month(1), in: workspace)

			try await shoot(.screen(.wallet), named: "wallet-full", sizes: Self.allSizes, in: workspace)
			try sidebar(named: "sidebar-full", in: workspace)
			let wallet = WalletModel(workspace: workspace)
			wallet.showsUsedUp = true
			wallet.selection = coffee
			for width in [674.0, 1188] {
				try drawAlone(WalletScreen(workspace: workspace, wallet: wallet).frame(width: width, height: width < 700 ? 1_600 : 1_300), named: "wallet-whole-page-\(Int(width))")
			}
			let before = AccentSelection.shared.choice
			defer { AccentSelection.shared.choice = before }
			for (accent, name) in [(RGBA(0x0b4f4a), "dark-accent"), (RGBA(0xfff3a0), "light-accent")] {
				AccentSelection.shared.choice = .custom(accent)
				try drawAlone(WalletScreen(workspace: workspace, wallet: wallet).frame(width: 1188, height: 1_300), named: "wallet-\(name)")
			}
			AccentSelection.shared.choice = before
			let account = try #require(workspace.cards.card(coffee)?.account?.id)
			try await shoot(.account(id: account), named: "card-full", sizes: Self.allSizes, in: workspace)
			try await shoot(.account(id: account), named: "card-details-open", level: .experienced, in: workspace)
			let metro = try #require(workspace.cards.cards.first { $0.name == "Metro Card" }?.account?.id)
			try await shoot(.account(id: metro), named: "card-transit", in: workspace)
			let books = try #require(workspace.cards.cards.first { $0.name == "Harbor Books" }?.account?.id)
			try await shoot(.account(id: books), named: "card-near-its-date", in: workspace)
			let away = try #require(workspace.cards.card(spent)?.account?.id)
			try await shoot(.account(id: away), named: "card-used-up", in: workspace)
		}
	}

	@Test func theUsedUpNoticeTakesAClick() async throws {
		try await withBudget { workspace in
			let coffee = try await addGiftCard("Corner Coffee", design: "dining", holding: 2_450, in: workspace)
			// With the backup folder's notice, a bill reminder would leave no room for the card's.
			workspace.dismissBillReminder()
			workspace.go(to: .screen(.wallet))
			let window = TakeoverWindow(size: CGSize(width: 1280, height: 800)) { WorkspaceView(model: workspace, tour: GuidedTour(defaults: InMemoryDefaults())) }
			defer { window.close() }
			_ = try await ConfirmButtonPressTests.find("wallet.card.\(coffee)", in: window)
			try await buy(2_450, on: coffee, daysAgo: 0, in: workspace)
			_ = try await ConfirmButtonPressTests.find("wallet.usedUp.putAway", in: window)
			await window.settle(1)
			window.click(try await window.middle(of: "wallet.usedUp.putAway"))
			_ = try await ConfirmButtonPressTests.find("card.putAway.confirm", in: window)
		}
	}

	@Test func longNamesAndLargeFigures() async throws {
		try await withBudget { workspace in
			let first = try await addGiftCard(Self.long, design: "aurora", holding: 123_456_789, expiry: Self.month(1), in: workspace)
			let short = try await addGiftCard("\(Self.long) II", design: "dining", holding: 1_000, in: workspace)
			try await buy(123_457_789, on: short, daysAgo: 1, in: workspace)
			try await addFace(.debit, "Everyday Debit for the Whole Household and Its Guests", design: "tiles", on: Self.checking, lastFour: "0077", in: workspace)
			try await shoot(.screen(.wallet), named: "wallet-long", in: workspace)
			try sidebar(named: "sidebar-long", in: workspace)
			let account = try #require(workspace.cards.card(first)?.account?.id)
			try await shoot(.account(id: account), named: "card-long", in: workspace)
			let overspent = try #require(workspace.cards.card(short)?.account?.id)
			try await shoot(.account(id: overspent), named: "card-long-short", in: workspace)
		}
	}

	@Test func anEmptyWallet() async throws {
		try await withScratch { library, workspace, scratch in
			let document = scratch.appending(path: "Household.veritas")
			let budget = NewBudget(name: "Household", currencyCode: "USD", numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false)
			await (try await library.createBudget(budget, saveAs: document)).close()
			await workspace.reopen(document: document)
			try #require(workspace.phase == .open)
			#expect(workspace.cards.page?.cards.isEmpty == true)
			try await shoot(.screen(.wallet), named: "wallet-empty", in: workspace)
			let account = try await addGiftCard("Corner Coffee", design: "coffee", holding: nil, in: workspace)
			try await shoot(.account(id: try #require(workspace.cards.card(account)?.account?.id)), named: "card-empty", in: workspace)
		}
	}

	/// Every dialog that adds or changes a card, whole, as wide as it opens.
	@Test func theCardForms() async throws {
		try await withBudget { workspace in
			_ = try await addGiftCard("Harbor Books", design: "books", holding: 7_500, in: workspace)
			let gift = form(in: workspace)
			await gift.load()
			try drawForm(gift, named: "form-gift-empty")
			gift.name = "Corner Coffee"
			gift.balance.type("24.50")
			gift.source.kind = .bought
			gift.source.paidFromID = Self.checking
			gift.source.fee.type("3.95")
			gift.expiryKind = .month
			await gift.refreshBudget()
			try drawForm(gift, named: "form-gift-bought")
			try drawForm(gift, showsMore: true, named: "form-gift-more-options")

			let credit = form(kind: .credit, in: workspace)
			await credit.load()
			credit.choose(account: try #require(credit.accounts.first { $0.refusal == nil }))
			credit.typeLastFour("0142")
			try drawForm(credit, named: "form-credit")
			credit.typeLastFour("0000 1111 2222 3333")
			credit.name = Self.long
			try drawForm(credit, named: "form-credit-refused-paste")

			let debit = form(kind: .debit, in: workspace)
			await debit.load()
			debit.choose(account: try #require(debit.accounts.first { $0.refusal == nil }))
			try drawForm(debit, named: "form-debit")

			let transit = form(kind: .transit, in: workspace)
			transit.name = "Metro Card"
			transit.envelope = .existing(categoryId: Self.diningOut)
			await transit.load()
			try drawForm(transit, named: "form-transit-loaded")
			transit.count(.asYouRide)
			transit.expiryKind = .day
			try drawForm(transit, named: "form-transit-riding")

			let ferry = try await add(.counted(name: "Ferry Pass", envelope: .existing(categoryId: Self.diningOut)), design: "harbor", in: workspace)
			let switching = form(.edit(try #require(workspace.cards.card(ferry))), in: workspace)
			await switching.load()
			switching.count(.asYouRide)
			switching.balance.type("12.75")
			await switching.refreshBudget()
			try drawForm(switching, named: "form-transit-switching")

			let books = try #require(workspace.cards.cards.first { $0.name == "Harbor Books" })
			let editing = form(.edit(books), in: workspace)
			await editing.load()
			editing.envelope = .existing(categoryId: Self.diningOut)
			await editing.refreshBudget()
			try drawForm(editing, named: "form-edit")

			let making = form(.makeCard(accountID: Self.checking, name: "Checking"), in: workspace)
			await making.load()
			try drawForm(making, named: "form-make-card")
		}
	}

	/// Each money dialog, as someone would leave it before Save, and what the page says once a card is used up.
	@Test func theMoneyDialogs() async throws {
		try await withBudget { workspace in
			let coffee = try await addGiftCard("Corner Coffee", design: "coffee", holding: 500, in: workspace)
			let long = try await addGiftCard(Self.long, design: "aurora", holding: 5_000, in: workspace)
			let metro = try await add(.storedValue(kind: .transit, name: "Metro Card", load: load(2_360), envelope: .existing(categoryId: Self.diningOut), followsPurchases: true), design: "crossing", in: workspace)
			let ferry = try await add(.counted(name: "Ferry Pass", envelope: .existing(categoryId: Self.diningOut)), design: "harbor", in: workspace)
			let loose = try await add(.storedValue(kind: .gift, name: "Harbor Books", load: load(7_500), envelope: .none, followsPurchases: false), design: "books", in: workspace)

			try drawMoney(try await money(.spend, on: coffee, in: workspace), named: "money-purchase-empty")
			let purchase = try await money(.spend, on: long, in: workspace)
			purchase.payee.type("Corner Coffee")
			purchase.amount.type("6.10")
			purchase.categoryID = Self.diningOut
			try await drawAsked(purchase, says: "6.10", named: "money-purchase")
			try drawAlone(
				CardMoneySheet(model: purchase).frame(width: Size.dialogMedium).background(.surfaceRaised).environment(\._colorSchemeContrast, .increased),
				named: "money-purchase-contrast"
			)
			let short = try await money(.spend, on: coffee, in: workspace)
			short.payee.type("Corner Coffee")
			short.amount.type("10.60")
			short.categoryID = Self.diningOut
			try await drawAsked(short, says: "10.60", named: "money-purchase-short")
			#expect(short.shortText == WalletFormWords.short("5.60") && short.offersRest, "None is picked, so the card is still short")
			short.restAccountID = Self.checking
			try await drawAsked(short, says: "5.00", "5.60", "Checking", named: "money-purchase-split")
			short.amount.type("-4")
			try await drawAsked(short, named: "money-purchase-refused")
			#expect(short.sentence?.refusal != nil && short.sentence?.text == nil && !short.offersRest)
			let ride = try await money(.spend, on: metro, in: workspace)
			ride.amount.type("2.75")
			try await drawAsked(ride, says: "2.75", named: "money-ride")

			try drawMoney(try await money(.load, on: coffee, in: workspace), named: "money-add-empty")
			let bought = try await money(.load, on: coffee, in: workspace)
			bought.amount.type("250000")
			bought.source.kind = .bought
			bought.source.paidFromID = Self.checking
			bought.source.fee.type("3.95")
			bought.source.feeEnvelopeID = Self.diningOut
			bought.source.chosenBudget = BudgetPlace(categoryId: nil)
			try await drawAsked(bought, says: "3.95", "Checking", named: "money-add-bought-below-zero")
			let reload = try await money(.load, on: metro, in: workspace)
			reload.amount.type("20")
			reload.source.paidFromID = Self.checking
			try await drawAsked(reload, says: "20.00", "Checking", named: "money-reload")
			let counted = try await money(.load, on: ferry, in: workspace)
			counted.amount.type("20")
			counted.source.paidFromID = Self.checking
			try await drawAsked(counted, says: "20.00", "Checking", named: "money-reload-counted")

			let update = try await money(.updateBalance, on: long, in: workspace)
			try drawMoney(update, named: "money-update-matches")
			update.amount.type("43.90")
			try await drawAsked(update, says: "6.10", named: "money-update")
			update.amount.type("60")
			try await drawAsked(update, says: "10.00", named: "money-update-more")
			let asks = try await money(.updateBalance, on: loose, in: workspace)
			asks.amount.type("70")
			try await drawAsked(asks, named: "money-update-asks")

			let left = WalletFormWords.putAwayLeft("Corner Coffee", amount: "5.00")
			try draw(TakeoverConfirm(title: WalletWords.putAwayTitle("Corner Coffee", deletes: false), message: left, cancelTitle: "Cancel", cancelTakesReturn: false, onCancel: nil) {
				ConfirmButton(WalletWords.updateBalance)
			}, width: Size.dialogConfirm, named: "put-away-holds-money")
			let erase = ConfirmOption(WalletFormWords.alsoErase(number: true, pin: true), isOn: .constant(false), identifier: "card.putAway.erase")
			try draw(TakeoverConfirm(
				title: WalletWords.putAwayTitle("Corner Coffee", deletes: false), message: WalletWords.putAwayMessage(deletes: false), option: erase, cancelTitle: "Cancel", cancelTakesReturn: false, onCancel: nil
			) {
				ConfirmButton(WalletWords.putAwayConfirm)
			}, width: Size.dialogConfirm, named: "put-away-erase")

			let last = try await money(.spend, on: coffee, in: workspace)
			last.amount.type("5")
			try #require(await last.save(), "\(last.problem ?? "")")
			let account = try #require(workspace.cards.card(coffee)?.account?.id)
			try await shoot(.account(id: account), named: "card-just-used-up", in: workspace)
			try await shoot(.screen(.wallet), named: "wallet-just-used-up", in: workspace, frames: { frames in
				let (notice, cards) = (try #require(frames["wallet.notices"]), try #require(frames["wallet.gift"]))
				#expect(abs(notice.minX + Spacing.s5 - cards.minX) < 1 && abs(notice.maxX - Spacing.s5 - cards.maxX) < 1, "the notice shares the cards' edges")
			})
		}
	}

	/// Card details, and the cards at the end of a bank or credit account's summary.
	@Test func cardDetailsAndTheCardsOnARegister() async throws {
		try await withBudget { workspace in
			let ferry = try await add(.counted(name: "Ferry Pass", envelope: .existing(categoryId: Self.diningOut)), design: "harbor", expiry: Self.month(1), in: workspace)
			try #require(await workspace.perform(.createAccount(account: NewAccount(name: "Harbor Visa", kind: .creditCard, startingBalance: 69_653, loan: nil))))
			let credit = try #require(workspace.cards.cards.first { $0.kind == .credit })
			let visa = try #require(credit.account?.id)
			try await shoot(.account(id: visa), named: "register-one-card", sizes: Self.allSizes, in: workspace, frames: facesAreWhole(1))
			try await addFace(.credit, Self.long, design: "night-flight", on: visa, lastFour: "0142", expiry: Self.month(1), in: workspace)
			for (name, design, digits) in [("Everyday Debit", "kingfisher", "0077"), ("Shared Debit", "tortoise", "0088"), ("Travel Debit", "aurora", "0099")] {
				try await addFace(.debit, name, design: design, on: Self.checking, lastFour: digits, in: workspace)
			}
			let long = try #require(workspace.cards.cards.first { $0.name == Self.long })
			_ = try await addGiftCard("Harbor Books", design: "books", holding: 7_500, in: workspace)
			let found = workspace.paletteIndex.results(for: "harbor")
			#expect(found.contains { $0.detail == "Harbor Books" })
			try drawAlone(PaletteResults(results: found, format: workspace.format, highlighted: .constant(found.first?.id), activate: { _ in }).frame(width: Size.palette).background(.surfaceRaised), named: "palette-cards")
			for (card, name) in [(ferry, "counted"), (credit.id, "credit"), (long.id, "credit-long")] {
				let model = CardDetailsModel(workspace: workspace, card: try #require(workspace.cards.card(card)))
				await model.load()
				try draw(CardDetailsSheet(model: model, actions: .init(edit: { _ in }, changeDesign: { _ in }, reload: { _ in })), named: "details-\(name)")
			}
			try await shoot(.account(id: visa), named: "register-two-cards", sizes: Self.allSizes, in: workspace, frames: facesAreWhole(2))
			try await shoot(.account(id: Self.checking), named: "register-more-cards", sizes: Self.allSizes, in: workspace, frames: facesAreWhole(2))
		}
	}

	/// Every face at its full size, and under the figures it starts where they do.
	private func facesAreWhole(_ count: Int) -> ([String: CGRect]) throws -> Void {
		{ frames in
			let faces = frames.filter { $0.key.hasPrefix("register.card.") }.map(\.value).sorted { $0.minX < $1.minX }
			try #require(faces.count == count)
			for face in faces {
				#expect(abs(face.width - Size.cardSmall) < 1 && abs(face.height - Size.cardSmall / CardFace.shape) < 1, "\(face)")
			}
			let (balance, cleared) = (try #require(frames["register.balance"]), try #require(frames["register.cleared"]))
			if faces[0].minY > cleared.maxY { #expect(abs(faces[0].minX - balance.minX) < 1, "\(faces[0].minX) under \(balance.minX)") }
		}
	}

	/// Five moments of a card on its way from the grid to its page, and of one on its way back.
	@Test func aCardOnItsWayToItsPage() throws {
		let slot = CGRect(x: 480, y: 170, width: 273, height: 273 / CardFace.shape)
		let header = CGRect(x: 24, y: 24, width: Size.cardHeader, height: Size.cardHeader / CardFace.shape)
		let strip = CardStrip(name: "Corner Coffee", caption: "Last used Nov 10", figure: "18.40", figureWord: "left")
		let card = CardFlight.Card(id: "coffee", art: .design(id: "coffee", colorway: 0), strip: strip)
		for isGoingBack in [false, true] {
			let (from, to) = isGoingBack ? (header, slot) : (slot, header)
			let frames = VStack(spacing: Spacing.s2) {
				ForEach([0, 0.25, 0.5, 0.75, 1], id: \.self) { progress in
					ZStack { FlyingCard(card: card, from: from, to: to, isGoingBack: isGoingBack, progress: progress) }
						.frame(width: 780, height: 360)
						.background(.surfaceWindow)
				}
			}
			try drawAlone(frames, named: isGoingBack ? "flight-back" : "flight-open")
		}
	}

	/// The pool, the whole card and the band halfway over, each on the card's own page size.
	@Test func theLamp() async throws {
		let art = CardArt.design(id: "coffee", colorway: 0)
		let light = { (point: UnitPoint?) in
			let lamp = CardLamp()
			lamp.form = CardArtCache.Key(design: "coffee", colorway: 0, isDark: true, width: Size.cardHeader, scale: 2)
			lamp.press(at: point)
			for _ in 0..<500 where lamp.radius == 0 { try await Task.sleep(for: .milliseconds(10)) }
			try #require(lamp.radius > 0)
			return lamp
		}
		let (pool, corner, whole) = (try await light(UnitPoint(x: 0.4, y: 0.5)), try await light(UnitPoint(x: 1, y: 1)), try await light(nil))
		let strip = CardFace.Strip.shown(CardStrip(name: "Corner Coffee", caption: "Last used Nov 10", figure: "18.40", figureWord: "left"))
		let view = HStack(spacing: Spacing.s4) {
			CardFace(art, strip: .art, lamp: pool).frame(width: Size.cardHeader)
			CardFace(art, strip: strip, lamp: corner).frame(width: Size.cardHeader)
			CardFace(art, strip: .art, lamp: whole).frame(width: Size.cardHeader)
			CardFace(art, strip: .art).overlay { CardArtView(art: art, showsOtherForm: true).mask { LampBand(progress: 0.5) }.clipShape(CardOutline()) }.frame(width: Size.cardHeader)
		}
		.padding(Spacing.s6)
		.background(.surfaceWindow)
		try drawAlone(view, named: "lamp")
	}

	@MainActor private final class Frames {
		var byID: [String: CGRect] = [:]
	}

	private func money(_ action: CardMoneyModel.Action, on card: String, in workspace: WorkspaceModel) async throws -> CardMoneyModel {
		let model = CardMoneyModel(workspace: workspace, card: try #require(workspace.cards.card(card)), action: action, pause: .zero)
		await model.load()
		return model
	}

	/// A dialog drawn before is still on, and asks for itself, and takes its question with it when it goes.
	private func drawAsked(_ model: CardMoneyModel, says expected: String..., named name: String) async throws {
		for _ in 0..<100 where !model.isAnswered {
			await model.refreshPreview()
			try await Task.sleep(for: .milliseconds(50))
		}
		try #require(model.isAnswered, "\(name) has no answer for what it says now")
		let said = model.sentence?.text ?? model.sentence?.refusal ?? ""
		for part in expected { #expect(said.contains(part), "\(name) says \(said)") }
		try drawMoney(model, named: name)
	}

	private func drawMoney(_ model: CardMoneyModel, named name: String) throws {
		try draw(CardMoneySheet(model: model), width: model.action == .spend ? Size.dialogMedium : Size.dialogSmall, named: name)
	}

	/// The number and PIN rows, and each password dialog. The numbers are zeros, so no picture holds one that could be real.
	@Test func numbersPINsAndThePassword() async throws {
		try await withBudget { workspace in
			let secrets = workspace.cardSecrets
			let card = try await addGiftCard("Corner Coffee", design: "coffee", holding: 3_000, expiry: Self.month(20), in: workspace)
			try await buy(550, on: card, daysAgo: 3, in: workspace)
			let plain = try await addGiftCard("Harbor Books", design: "books", holding: 7_500, in: workspace)
			let adding = form(.edit(try #require(workspace.cards.card(card))), in: workspace)
			await adding.load()
			adding.number.text = String(repeating: "0", count: 19)
			adding.pin.text = "0000"
			try drawForm(adding, named: "form-number-typed")

			let saving = Task { await adding.save() }
			try await opened(.set, in: secrets)
			try draw(CardPasswordSheet(secrets: secrets, dialog: .set), named: "password-set")
			await secrets.set("short")
			try draw(CardPasswordSheet(secrets: secrets, dialog: .set, new: "short", again: "short"), named: "password-set-too-short")
			secrets.isRetyping(current: false)
			try draw(CardPasswordSheet(secrets: secrets, dialog: .set, new: Self.password, again: "paper lantern owl", mismatch: WalletFormWords.noMatch), named: "password-set-no-match")
			await secrets.set(Self.password)
			_ = try #require(await saving.value, "\(adding.problem ?? "")")

			let editing = form(.edit(try #require(workspace.cards.card(card))), in: workspace)
			await editing.load()
			try drawForm(editing, named: "form-number-saved")
			editing.number.replace()
			editing.pin.erase()
			try drawForm(editing, named: "form-number-replacing")

			let account = try #require(workspace.cards.card(card)?.account?.id)
			try await shoot(.account(id: account), named: "card-number-hidden", sizes: Self.allSizes, in: workspace)
			try await shoot(.account(id: account), named: "card-number-shown", sizes: Self.allSizes, in: workspace) {
				await secrets.show(.number, on: card)
				await secrets.show(.pin, on: card)
			}
			try await shoot(.account(id: try #require(workspace.cards.card(plain)?.account?.id)), named: "card-no-number", in: workspace)

			let damaged = CardSecrets.Key(cardID: card, field: .number)
			secrets.damaged = [damaged]
			try await shoot(.account(id: account), named: "card-number-damaged", in: workspace)
			editing.number.keep()
			editing.pin.keep()
			try drawForm(editing, named: "form-number-damaged")
			secrets.damaged = []

			let longNumber = form(.edit(try #require(workspace.cards.card(plain))), in: workspace)
			await longNumber.load()
			longNumber.number.text = String(repeating: "0", count: 30)
			try #require(await longNumber.save() != nil, "\(longNumber.problem ?? "")")
			try await shoot(.account(id: try #require(workspace.cards.card(plain)?.account?.id)), named: "card-number-long", in: workspace) { await secrets.show(.number, on: plain) }

			secrets.changePassword()
			try draw(CardPasswordSheet(secrets: secrets, dialog: .change), named: "password-change")
			_ = await secrets.change(from: "not the password", to: "another paper lantern")
			try draw(CardPasswordSheet(secrets: secrets, dialog: .change, current: "not the password", new: "another paper lantern", again: "another paper lantern"), named: "password-change-wrong")
			secrets.close()

			await secrets.lock()
			let showing = Task { await secrets.show(.number, on: card) }
			try await opened(.enter, in: secrets)
			try draw(CardPasswordSheet(secrets: secrets, dialog: .enter), named: "password-enter")
			secrets.problem = CardSecrets.Problem(text: WalletFormWords.passwordDamaged, offersErase: true, isAboutCurrent: false)
			try draw(CardPasswordSheet(secrets: secrets, dialog: .enter), named: "password-damaged")
			await secrets.enter("not the password")
			try draw(CardPasswordSheet(secrets: secrets, dialog: .enter, current: "not the password"), named: "password-enter-wrong")
			secrets.close()
			await showing.value

			try draw(TakeoverConfirm(title: WalletFormWords.forgotTitle(secrets.cardCount), message: WalletFormWords.forgotMessage, cancelTitle: "Cancel", cancelTakesReturn: true, onCancel: nil) {
				ConfirmButton(WalletFormWords.forgotButton, role: .destructive)
			}, width: Size.dialogConfirm, named: "password-forgot")
			try draw(TakeoverConfirm(title: WalletFormWords.eraseTitle(number: true, pin: false), message: WalletFormWords.eraseMessage, cancelTitle: "Cancel", cancelTakesReturn: false, onCancel: nil) {
				ConfirmButton(WalletFormWords.eraseConfirm, role: .destructive)
			}, width: Size.dialogConfirm, named: "number-erase")
			try draw(TakeoverConfirm(title: WalletWords.removeTitle("Ferry Pass"), message: WalletWords.removeMessage(number: true, pin: true), cancelTitle: "Cancel", cancelTakesReturn: false, onCancel: nil) {
				ConfirmButton(WalletWords.removeConfirm, role: .destructive)
			}, width: Size.dialogConfirm, named: "card-remove")
			let toasts = ToastCenter()
			toasts.show(WalletFormWords.copied(pin: false))
			try drawAlone(ToastOverlay(center: toasts).frame(width: 674, height: 120).background(.surfaceWindow), named: "toast-copied")
		}
	}

	/// The ring, a used-up card's page and an ordinary register, in the two accents that are hardest to read.
	@Test func theHardestAccents() async throws {
		try await withBudget { workspace in
			let used = try await addGiftCard("Matinee Club", design: "movies", holding: 1_200, in: workspace)
			let open = try await addGiftCard("Corner Coffee", design: "coffee", holding: 3_000, in: workspace)
			try await buy(1_200, on: used, daysAgo: 5, in: workspace)
			try await perform(.putAway(cardId: used), in: workspace)
			let wallet = WalletModel(workspace: workspace)
			let cards = try [open, used].map { try #require(workspace.cards.card($0)) }
			let before = AccentSelection.shared.choice
			defer { AccentSelection.shared.choice = before }
			for (accent, name) in [(RGBA(0x0b4f4a), "dark-accent"), (RGBA(0xfff3a0), "light-accent")] {
				AccentSelection.shared.choice = .custom(accent)
				let tiles = HStack(spacing: Spacing.s4) {
					ForEach(cards) { card in
						WalletCardTile(card: card, words: wallet.words(card), art: CardArt(card, in: workspace.cards), isSelected: true, hasKeyFocus: true, menuRequests: 0, isDragged: false, lamp: nil, open: {}, drag: { _, _ in }) { EmptyView() }
							.frame(width: 273)
					}
				}
				.padding(Spacing.s6)
				.background(.surfaceWindow)
				try drawAlone(tiles, named: "ring-\(name)")
				try await shoot(.account(id: try #require(cards[1].account?.id)), named: "card-used-up-\(name)", in: workspace)
			}
			AccentSelection.shared.choice = before
			try await shoot(.account(id: Self.checking), named: "register-ordinary", sizes: [("small", WorkspaceWindow.minimumSize)], in: workspace)
		}
	}

	@Test func theDesignPicker() throws {
		let strip = CardStrip(name: "Corner Coffee", figure: "24.50", figureWord: "left")
		let picture = try CardPictureFile.jpeg(of: try Self.photo(), crop: CardPicturePlacing(try Self.photo()).crop)
		let owed = CardStrip(name: "Harbor Visa", figure: "612.33", figureWord: "owed")
		for (kind, look, name) in [
			(CardKind.gift, CardLook(design: "coffee", colorway: 1, picture: nil), "gift"),
			(.transit, CardLook(design: "harbor", colorway: 0, picture: nil), "transit"),
			(.credit, CardLook(design: "night-flight", colorway: 0, picture: picture), "picture")
		] {
			let picker = CardDesignPicker(kind: kind, words: kind == .credit ? owed : strip, look: look) { _ in }
			try drawAlone(picker.frame(width: Size.dialogLarge, height: Size.dialogLargeHeight).background(.surfaceRaised), named: "designs-\(name)")
		}
		let short = CardDesignPicker(kind: .debit, words: strip, look: CardLook(design: "tortoise", colorway: 0, picture: nil)) { _ in }
		try drawAlone(short.frame(width: Size.dialogLarge, height: 512).background(.surfaceRaised), named: "designs-smallest-window")
		for (query, name) in [("harb", "found"), ("zzzz", "none")] {
			let searched = CardDesignPicker(kind: .gift, words: strip, look: CardLook(design: "coffee", colorway: 0, picture: nil), query: query) { _ in }
			try drawAlone(searched.frame(width: Size.dialogLarge, height: Size.dialogLargeHeight).background(.surfaceRaised), named: "designs-search-\(name)")
		}
		let placer = CardPicturePlacer(placing: CardPicturePlacing(try Self.photo()), kind: .credit, words: strip) { _ in }
		try drawAlone(placer.frame(width: Size.dialogMedium).background(.surfaceRaised), named: "picture-placing")
	}

	private func form(_ purpose: CardFormModel.Purpose = .add, kind: CardKind = .gift, in workspace: WorkspaceModel) -> CardFormModel {
		CardFormModel(workspace: workspace, purpose: purpose, kind: kind) { CardCatalog.suggestion(from: $0.designs, besides: $1).id }
	}

	private func drawForm(_ model: CardFormModel, showsMore: Bool = false, named name: String) throws {
		try drawAlone(CardFormSheet(model: model, showsMore: showsMore).frame(width: Size.dialogMedium).background(.surfaceRaised), named: name)
	}

	/// A made-up photo with a band of color every few points, so a crop is easy to read.
	private func draw(_ dialog: some View, width: CGFloat = Size.dialogSmall, named name: String) throws {
		try drawAlone(dialog.frame(width: width).background(.surfaceRaised), named: name)
	}

	private func opened(_ dialog: CardSecrets.Dialog, in secrets: CardSecrets) async throws {
		for _ in 0..<500 where secrets.dialog != dialog { try await Task.sleep(for: .milliseconds(10)) }
		try #require(secrets.dialog == dialog)
	}

	private static func photo() throws -> CGImage {
		let size = CGSize(width: 1_600, height: 1_400)
		let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
		for band in 0..<14 {
			context.setFillColor(CGColor(srgbRed: Double(band) / 14, green: 0.45, blue: 1 - Double(band) / 20, alpha: 1))
			context.fill(CGRect(x: 0, y: CGFloat(band) * 100, width: size.width, height: 100))
		}
		context.setFillColor(CGColor(srgbRed: 1, green: 0.9, blue: 0.6, alpha: 1))
		context.fillEllipse(in: CGRect(x: 550, y: 450, width: 500, height: 500))
		return try #require(context.makeImage())
	}

	/// At rest, then raised under the pointer.
	@Test func aCardUnderThePointer() throws {
		let strip = CardStrip(name: "Corner Coffee", caption: "Last used Nov 10", figure: "18.40", figureWord: "left")
		let view = HStack(spacing: Spacing.s4) {
			CardFace(.design(id: "coffee", colorway: 0), strip: .shown(strip)).frame(width: 273)
			CardFace(.design(id: "coffee", colorway: 0), strip: .shown(strip), isRaised: true).frame(width: 273).offset(y: -2)
		}
		.padding(Spacing.s6)
		.background(.surfaceWindow)
		try drawAlone(view, named: "card-raised")
	}

	/// A window's own sidebar is glass, which a view can't draw into a picture.
	private func sidebar(named name: String, in workspace: WorkspaceModel) throws {
		try drawAlone(SidebarView(model: workspace).frame(width: Size.sidebar, height: 900).background(.surfaceRaised), named: name)
	}

	private func drawAlone(_ view: some View, in appearances: [(NSAppearance.Name, String)] = Self.appearances, named name: String) throws {
		for (appearance, suffix) in appearances {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).environment(\.rendersOffscreen, true))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			defer { window.close() }
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.3))
			try write(host, named: "\(name)-\(suffix)")
		}
	}

	// MARK: The budget

	private func withScratch(_ body: (CoreBudgetLibrary, WorkspaceModel, URL) async throws -> Void) async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-wallet-shot-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (library, panels) = RealBudgets.library(in: scratch)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
		do {
			try await body(library, workspace, scratch)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}

	private func withBudget(_ body: (WorkspaceModel) async throws -> Void) async throws {
		try await withScratch { _, workspace, _ in
			await workspace.importActualZip(RealBudgets.fixture("all-features"))
			try #require(workspace.phase == .open)
			try await body(workspace)
		}
	}

	private static func day(_ ago: Int) -> String {
		let day = Calendar.current.date(byAdding: .day, value: -ago, to: AppClock.shared.now) ?? AppClock.shared.now
		return WorkspaceModel.today(day)
	}

	private static func month(_ ahead: Int) -> String {
		let first = CivilDate.date(String(day(0).prefix(7)) + "-01") ?? AppClock.shared.now
		return String(WorkspaceModel.today(Calendar.current.date(byAdding: .month, value: ahead, to: first) ?? first).prefix(7))
	}

	private func perform(_ command: WalletCommand, in workspace: WorkspaceModel) async throws {
		try #require(await workspace.perform(.wallet(command: command, today: Self.day(0))), "\(String(describing: workspace.alert))")
	}

	private func load(_ amount: Int64) -> CardLoad {
		CardLoad(amount: amount, date: Self.day(12), source: .alreadyHad, payee: nil, notes: nil)
	}

	@discardableResult
	private func add(_ card: NewCard, design: String, expiry: String? = nil, in workspace: WorkspaceModel) async throws -> String {
		let id = UUID().uuidString.lowercased()
		try await perform(.addCard(cardId: id, look: CardLook(design: design, colorway: 0, picture: nil), expiry: expiry, card: card), in: workspace)
		return id
	}

	private func addGiftCard(_ name: String, design: String, holding amount: Int64?, expiry: String? = nil, in workspace: WorkspaceModel) async throws -> String {
		try await add(.storedValue(kind: .gift, name: name, load: amount.map(load), envelope: .giftCards, followsPurchases: true), design: design, expiry: expiry, in: workspace)
	}

	private func addFace(_ kind: CardKind, _ name: String, design: String, on account: String, lastFour: String, expiry: String? = nil, in workspace: WorkspaceModel) async throws {
		try await add(.face(kind: kind, name: name, accountId: account, print: CardPrint(lastFour: lastFour, nameOnCard: nil)), design: design, expiry: expiry, in: workspace)
	}

	private func buy(_ amount: Int64, on card: String, daysAgo: Int, in workspace: WorkspaceModel) async throws {
		try await perform(.recordPurchase(cardId: card, purchase: CardPurchase(
			id: UUID().uuidString.lowercased(), amount: amount, date: Self.day(daysAgo), payee: .named(name: "Corner Coffee"),
			categoryId: Self.diningOut, notes: nil, rest: nil
		)), in: workspace)
	}

	// MARK: The window

	private static let appearances = [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")]

	private func shoot(_ destination: Destination, named name: String, sizes: [(String, CGSize)] = sizes, level: ExperienceLevel = .default, in workspace: WorkspaceModel, onceOpen: () async -> Void = {}, frames check: (([String: CGRect]) throws -> Void)? = nil) async throws {
		_ = NSApplication.shared
		workspace.go(to: destination)
		workspace.dismissBillReminder()
		workspace.dismissals.dismiss(BackupFolderReminder.askID, saying: "\(BackupWords.folderBanner)|", lasts: .thisOpening)
		let suite = TestDefaults.suite("veritas-wallet-shot")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		for (sizeName, size) in sizes {
			for (appearance, suffix) in Self.appearances {
				let frames = Frames()
				let window = FixedSizeWindow(
					contentRect: NSRect(origin: .zero, size: size),
					styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
				)
				window.animationBehavior = .none
				window.isReleasedWhenClosed = false
				window.alphaValue = 0
				window.ignoresMouseEvents = true
				window.appearance = NSAppearance(named: appearance)
				defer { window.close() }
				let hosting = NSHostingController(rootView: WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults))
					.frame(minWidth: WorkspaceWindow.minimumSize.width, minHeight: WorkspaceWindow.minimumSize.height)
					.tint(Color.accentFill)
					.environment(\.experienceLevel, level)
					.environment(\.frameReported) { id, frame in frames.byID[id] = frame }
					.environment(\.rendersOffscreen, true))
				hosting.sizingOptions = [.minSize]
				window.contentViewController = hosting
				window.setContentSize(size)
				window.orderFront(nil)
				for step in 0..<50 {
					if step == 15 { await onceOpen() }
					try await Task.sleep(for: .milliseconds(30))
					window.layoutIfNeeded()
				}
				#expect(window.frame.width == size.width)
				try check?(frames.byID)
				let frame = try #require(window.contentView?.superview)
				try write(frame, named: "\(name)-\(sizeName)-\(suffix)")
			}
		}
	}

	private func write(_ view: NSView, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
		view.cacheDisplay(in: view.bounds, to: bitmap)
		let png = try #require(bitmap.representation(using: .png, properties: [:]))
		try png.write(to: Self.output.appending(path: "\(name).png"))
	}
}
