import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The Wallet and a card's own page in the whole window, light and dark, at the smallest window and
/// a large one, into target/screenshots/wallet. Every card is invented.
@MainActor
@Suite(.serialized)
struct WalletScreenshotTests {
	private static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/wallet")
		.standardizedFileURL
	private static let sizes = [("small", WorkspaceWindow.minimumSize), ("large", CGSize(width: 1440, height: 900))]
	private static let allSizes = sizes + [("medium", CGSize(width: 1280, height: 800))]
	private static let diningOut = "fffcd498-80e7-4984-b378-87cee6b5625c"
	private static let checking = "0a1c000f-c328-42b8-8966-a4be59a2504b"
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
			gift.source = .bought
			gift.paidFromID = Self.checking
			gift.fee.type("3.95")
			gift.expiryKind = .month
			await gift.refreshBudget()
			try drawForm(gift, named: "form-gift-bought")

			let credit = form(kind: .credit, in: workspace)
			await credit.load()
			credit.choose(account: try #require(credit.accounts.first { $0.refusal == nil }))
			credit.typeLastFour("0142")
			try drawForm(credit, named: "form-credit")
			credit.typeLastFour("0000 1111 2222 3333")
			credit.name = Self.long
			try drawForm(credit, named: "form-credit-refused-paste")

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

	@Test func theDesignPicker() throws {
		let strip = CardStrip(name: "Corner Coffee", figure: "24.50", figureWord: "left")
		let picture = try CardPictureFile.jpeg(of: try Self.photo(), crop: CardPicturePlacing(try Self.photo()).crop)
		for (kind, look, name) in [
			(CardKind.gift, CardLook(design: "coffee", colorway: 1, picture: nil), "gift"),
			(.transit, CardLook(design: "harbor", colorway: 0, picture: nil), "transit"),
			(.credit, CardLook(design: "night-flight", colorway: 0, picture: picture), "picture")
		] {
			let picker = CardDesignPicker(kind: kind, words: strip, look: look) { _ in }
			try drawAlone(picker.frame(width: Size.dialogLarge, height: Size.dialogLargeHeight).background(.surfaceRaised), named: "designs-\(name)")
		}
		let short = CardDesignPicker(kind: .debit, words: strip, look: CardLook(design: "tortoise", colorway: 0, picture: nil)) { _ in }
		try drawAlone(short.frame(width: Size.dialogLarge, height: 512).background(.surfaceRaised), named: "designs-smallest-window")
		let placer = CardPicturePlacer(placing: CardPicturePlacing(try Self.photo()), words: strip) { _ in }
		try drawAlone(placer.frame(width: Size.dialogMedium).background(.surfaceRaised), named: "picture-placing")
	}

	private func form(_ purpose: CardFormModel.Purpose = .add, kind: CardKind = .gift, in workspace: WorkspaceModel) -> CardFormModel {
		CardFormModel(workspace: workspace, purpose: purpose, kind: kind) { CardCatalog.suggestion(from: $0.designs, besides: $1).id }
	}

	private func drawForm(_ model: CardFormModel, named name: String) throws {
		try drawAlone(CardFormSheet(model: model).frame(width: Size.dialogMedium).background(.surfaceRaised), named: name)
	}

	/// A made-up photo with a band of color every few points, so a crop is easy to read.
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

	private func drawAlone(_ view: some View, named name: String) throws {
		for (appearance, suffix) in Self.appearances {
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

	private func shoot(_ destination: Destination, named name: String, sizes: [(String, CGSize)] = sizes, level: ExperienceLevel = .default, in workspace: WorkspaceModel) async throws {
		_ = NSApplication.shared
		workspace.go(to: destination)
		workspace.dismissBillReminder()
		workspace.dismissals.dismiss("backupFolderBanner", saying: "\(BackupWords.folderBanner)|", lasts: .thisOpening)
		let suite = "veritas-wallet-shot-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		for (sizeName, size) in sizes {
			for (appearance, suffix) in Self.appearances {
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
					.environment(\.rendersOffscreen, true))
				hosting.sizingOptions = [.minSize]
				window.contentViewController = hosting
				window.setContentSize(size)
				window.orderFront(nil)
				for _ in 0..<50 {
					try await Task.sleep(for: .milliseconds(30))
					window.layoutIfNeeded()
				}
				#expect(window.frame.width == size.width)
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
