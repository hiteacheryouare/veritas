import AppKit
import PDFKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Wrapped's story on the stub budget, into target/screenshots/wrapped: every
/// moment as a story screen and as a share card, with and without amounts, the
/// archive page, and the portrait PDF. The redacted PDF is read back as text
/// and checked for money amounts.
@MainActor
@Suite(.processGlobals)
struct WrappedScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/wrapped")
		.standardizedFileURL
	static let today = "2026-12-05"

	private func model(year: Int32 = 2026, today: String = today) async -> (WorkspaceModel, WrappedModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = WrappedModel(workspace: workspace, year: year, today: today)
		await model.load()
		return (workspace, model)
	}

	private func renderedText(_ moments: [WrappedMoment], credit: String) throws -> String {
		let data = try #require(WrappedExport.pdf(moments, credit: credit))
		let pdf = try #require(PDFDocument(data: data))
		#expect(pdf.pageCount == moments.count, "a page per moment")
		return try #require(pdf.string).split(whereSeparator: \.isWhitespace).joined(separator: " ")
	}

	@Test func theStoryHasEveryMomentForTheStubYear() async throws {
		let (_, model) = await model()
		#expect(model.moments.map(\.kind) == [.opening, .ledger, .category, .payee, .paidDown, .shape, .quietDays, .goals, .netWorth])
		#expect(model.story?.moment(.goals)?.detail == "Vet bill in April and Winter tires in October.", "N4, by month")
		#expect(model.title == "Wrapped 2026 so far")
		#expect(model.story?.credit == "2026 Wrapped, through December 5")
	}

	@Test func theArchiveListsTheStubYearsByTheSeason() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let december = WrappedArchiveModel(workspace: workspace, today: "2026-12-05")
		await december.load()
		#expect(december.years == [2026, 2025])
		#expect(december.currentYear == 2026)
		let november = WrappedArchiveModel(workspace: workspace, today: "2026-11-15")
		await november.load()
		#expect(november.years == [2025])
		#expect(november.currentYear == nil)
	}

	@Test func everyMomentAsAStoryScreenAndAShareCard() async throws {
		let (_, model) = await model()
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for redacted in [false, true] {
			let story = try #require(model.story(redacted: redacted, hidesNames: redacted))
			for moment in story.moments {
				let png = try #require(WrappedExport.png(moment, credit: story.credit))
				let image = try #require(NSBitmapImageRep(data: png))
				#expect(image.pixelsWide == 1080 && image.pixelsHigh == 1350, "\(moment.kind)")
				try png.write(to: Self.output.appending(path: "card-\(moment.kind.rawValue)\(redacted ? "-hidden" : "").png"))
			}
		}
		for moment in try #require(model.story(redacted: false)).moments {
			try render(WrappedMomentView(moment: moment, style: .story), named: "story-\(moment.kind.rawValue)", size: CGSize(width: 1400, height: 900))
		}
	}

	@Test func theQuietDaysCalendarFitsTheSmallestWindow() async throws {
		let (_, model) = await model()
		let moment = try #require(model.story(redacted: false)?.moment(.quietDays))
		try render(WrappedMomentView(moment: moment, style: .story), named: "story-quietDays-small", size: CGSize(width: 900, height: 560))
	}

	@Test func everyMomentsInkReadsOnItsSurface() {
		for kind in WrappedMoment.Kind.allCases {
			let theme = WrappedTheme.tokens(kind)
			let channels = [theme.ink.light.red, theme.ink.light.green, theme.ink.light.blue].map { UInt32(($0 * 255).rounded()) }
			let ink = Contrast.over(RGBA(channels[0] << 16 | channels[1] << 8 | channels[2], alpha: 0.9), theme.background.light)
			#expect(Contrast.ratio(ink, theme.background.light) >= 4.5, "\(kind): text")
			#expect(Contrast.ratio(theme.accent.light, theme.background.light) >= 3, "\(kind): the highlighted mark")
		}
	}

	@Test func thePDFIsPortraitWithAPagePerMoment() async throws {
		let (_, model) = await model()
		let story = try #require(model.story(redacted: true))
		let data = try #require(WrappedExport.pdf(story.moments, credit: story.credit))
		let pdf = try #require(PDFDocument(data: data))
		for index in 0..<pdf.pageCount {
			let bounds = try #require(pdf.page(at: index)).bounds(for: .mediaBox)
			#expect(bounds.height > bounds.width, "page \(index + 1) is portrait")
		}
	}

	@Test func theRedactedPDFDrawsNoMoneyAmount() async throws {
		let (_, model) = await model()
		let redacted = try #require(model.story(redacted: true))
		let shown = try #require(model.story(redacted: false))
		let hidden = try renderedText(redacted.moments, credit: redacted.credit)
		#expect(hidden.contains("36.1%"), "the core's share for Rent")
		#expect(hidden.contains("72.9%"), "the ledger figure")
		#expect(!hidden.contains("$"), "no currency symbol")
		#expect(hidden.firstMatch(of: /\d\.\d\d(?![\d%])/) == nil, "no two-place figure")
		for amount: Int64 in [8_421_000, 6_140_000, 2_281_000, 1_980_000, 812_000, 3_983_000, 520_000, 960_000, 575_000, 11_183_000, 7_150_000] {
			#expect(!hidden.contains(model.format.amount(amount)), "\(amount)")
		}
		let withAmounts = try renderedText(shown.moments, credit: shown.credit)
		#expect(withAmounts.contains("$19,800.00"))
		#expect(withAmounts.contains("$84,210.00"))
		#expect(!withAmounts.contains("72.9% of what came in"), "no redacted twin in the shown export")
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		try #require(WrappedExport.pdf(shown.moments, credit: shown.credit)).write(to: Self.output.appending(path: "wrapped.pdf"))
	}

	@Test func thePDFHoldsNoNameWithNamesOffAndNoAmountWithAmountsOff() async throws {
		let (_, model) = await model()
		let report = try #require(model.report)
		let names = [report.budgetName, report.topPayees.first?.name, report.reachedGoals.first?.name].compactMap(\.self).filter { !$0.isEmpty }
		#expect(names.count == 3, "a budget, a payee and a goal to look for: \(names)")
		let choice = WrappedPDFChoice()
		for (amounts, shown) in [(false, true), (true, true), (false, false), (true, false)] {
			choice.showsAmounts = amounts
			choice.showsNames = shown
			let story = try #require(model.pdfStory(choice))
			let text = try renderedText(story.moments, credit: story.credit)
			let label = "amounts \(amounts), names \(shown)"
			for name in names {
				#expect(text.contains(name) == shown, "\(name): \(label)")
			}
			#expect(text.contains("Rent"), "category names stay: \(label)")
			#expect(text.contains("$") == amounts, "\(label)")
		}
	}

	/// The full-bleed story (design/layouts.md §3) at the two window sizes:
	/// every moment, then the wall.
	@Test func theStoryFillsTheWindowAtBothSizes() async throws {
		let (workspace, model) = await model()
		for size in [CGSize(width: 1280, height: 800), CGSize(width: 900, height: 560)] {
			for index in model.moments.indices {
				model.show(index)
				try render(WrappedStoryView(workspace: workspace, model: model), named: "full-\(index + 1)-\(model.moments[index].kind.rawValue)-\(Int(size.width))", size: size, settle: 0.8)
			}
			model.showWall()
			#expect(model.isOnWall)
			try render(WrappedStoryView(workspace: workspace, model: model), named: "full-wall-\(Int(size.width))", size: size, settle: 0.8)
			model.hidesAmounts = true
			try render(WrappedStoryView(workspace: workspace, model: model), named: "full-wall-hidden-\(Int(size.width))", size: size, settle: 0.8)
			model.hidesAmounts = false
		}
	}

	/// The whole wall as one picture, drawn on the Mac: 2560 by 1600, amounts
	/// and names off until turned on, through the same sheet as a card.
	@Test func theWallSharesAsOneLocalPicture() async throws {
		let (workspace, model) = await model()
		model.showWall()
		let card = try #require(model.shareCard())
		#expect(card.isWall)
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for shows in [false, true] {
			card.showsAmounts = shows
			card.showsNames = shows
			let png = try #require(WrappedExport.png(card))
			let image = try #require(NSBitmapImageRep(data: png))
			#expect(image.pixelsWide == 2560 && image.pixelsHigh == 1600)
			try png.write(to: Self.output.appending(path: "wall\(shows ? "" : "-hidden").png"))
		}
		card.showsAmounts = false
		card.showsNames = false
		try render(WrappedShareSheet(card: card, workspace: workspace), named: "share-wall-sheet", size: CGSize(width: 640, height: 560))
	}

	@Test func theWallTitleAndCreditNeverGroupTheYear() {
		#expect(WrappedWords.wallTitle(2026) == "That was 2026.")
		#expect(WrappedWords.credit(budget: "Household", year: 2026) == "Household · 2026")
		#expect(WrappedWords.watch(2026) == "Watch 2026 Wrapped")
	}

	@Test func theArchivePage() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		for (name, today) in [("archive-december", "2026-12-05"), ("archive-november", "2026-11-15")] {
			let archive = WrappedArchiveModel(workspace: workspace, today: today)
			await archive.load()
			for size in [CGSize(width: 1280, height: 800), CGSize(width: 900, height: 560)] {
				try render(WrappedScreen(workspace: workspace, archive: archive), named: "\(name)-\(Int(size.width))", size: size)
			}
		}
	}

	@Test func anEmptyYearIsTheOpeningAlone() async throws {
		let (_, model) = await model(year: 2024)
		#expect(model.moments.map(\.kind) == [.opening])
		#expect(model.moment?.detail == "Nothing was recorded in 2024.")
		try render(WrappedMomentView(moment: try #require(model.moment), style: .story), named: "story-empty", size: CGSize(width: 1400, height: 900))
	}

	/// A second lets a moment's first-view entrance (at most 700 ms) finish before the capture.
	func render(_ view: some View, named name: String, size: CGSize, settle: TimeInterval = 1) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceWindow))
			host.frame.size = size
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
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
