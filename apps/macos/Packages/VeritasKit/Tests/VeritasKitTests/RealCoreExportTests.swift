import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// D86 phase 5 through the real core: the YNAB-compatible CSV zip and OFX 2.2,
/// prepared before anything is saved so the shell can show what they leave out (XPR-2).
@MainActor
struct RealCoreExportTests {
	private static let usd = NewBudget(
		name: "Export",
		currencyCode: "USD",
		numberStyle: .commaDot,
		accounts: [StartingAccount(name: "Checking", type: .checking, balance: 250_000)],
		hasRetirementPlan: false,
		hasHealthSavingsAccount: false
	)

	@Test func theYNABZipHoldsThePlanFileAndTheReadmeAndSaysWhatItLeavesOut() async throws {
		try await RealBudget.with { budget in
			let file = try #require(await budget.workspace.prepareYnabExport())
			#expect(file.fileName == "veritas-ynab.zip")
			#expect(file.bytes.starts(with: Data("PK".utf8)))
			for name in ["Veritas Plan.csv", "README.txt", "Accounts/"] {
				#expect(file.bytes.range(of: Data(name.utf8)) != nil, Comment(rawValue: name))
			}
			#expect(file.losses.contains { $0.hasPrefix("Only each transaction's date, payee, memo and amount can go into YNAB by file") })
			#expect(file.losses.contains { $0.contains("YNAB can't import a plan file") })
			#expect(budget.workspace.alert == nil)
		}
	}

	@Test func anOFXFileIsStampedWithTheAppClockAndBalancesToTheAccount() async throws {
		try await RealBudget.with { budget in
			await budget.workspace.createBudget(Self.usd)
			let file = try #require(await budget.workspace.prepareOfxExport())
			#expect(file.fileName == "Checking.ofx")
			let text = try #require(String(data: file.bytes, encoding: .utf8))
			#expect(text.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>\n<?OFX OFXHEADER=\"200\" VERSION=\"220\""))
			let stamp = try #require(text.firstMatch(of: /<DTSERVER>(\d{14})\[0:GMT\]<\/DTSERVER>/)?.1)
			let seconds = Int64(AppClock.shared.now.timeIntervalSince1970)
			var utc = Calendar(identifier: .gregorian)
			utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
			let date = utc.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(seconds)))
			#expect(stamp.hasPrefix(String(format: "%04d%02d%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0)))
			#expect(text.contains("<CURDEF>USD</CURDEF>"))
			#expect(text.contains("<BALAMT>2500.00</BALAMT>"))
			#expect(file.losses.contains { $0.contains("can't go into an OFX file") })
		}
	}

	@Test func aBudgetWithNoCurrencyIsRefusedForOFXAndExplainsWhy() async throws {
		try await RealBudget.with("small") { budget in
			let file = await budget.workspace.prepareOfxExport()
			#expect(file == nil)
			let shown = [budget.workspace.alert?.title, budget.workspace.alert?.message].compactMap { $0 }.joined(separator: " ")
			#expect(shown.contains("Choose the budget's currency in Settings before exporting to OFX"), Comment(rawValue: shown))
		}
	}

	@Test func theJSONExportIsPreparedWithoutShowingAnythingOrWritingAFile() async throws {
		try await RealBudget.with { budget in
			let file = try #require(await budget.workspace.prepareJsonExport())
			#expect(file.fileName.hasSuffix(".json"), Comment(rawValue: file.fileName))
			#expect(try JSONSerialization.jsonObject(with: file.bytes) is [String: Any])
			#expect(budget.workspace.alert == nil, "the losses are shown by the shell before the save panel")
		}
	}

	@Test func theCSVExportIsAZipPreparedWithItsReadme() async throws {
		try await RealBudget.with { budget in
			let file = try #require(await budget.workspace.prepareCsvExport())
			#expect(file.fileName.hasSuffix(".zip"), Comment(rawValue: file.fileName))
			#expect(file.bytes.starts(with: Data("PK".utf8)))
			for name in ["transactions.csv", "accounts.csv", "categories.csv", "budget.csv", "README.txt"] {
				#expect(file.bytes.range(of: Data(name.utf8)) != nil, Comment(rawValue: name))
			}
			#expect(budget.workspace.alert == nil)
		}
	}

	@Test func anActualExportSaysWhatStaysOnThisMacOnlyWhilePacketsAreStillKeptHere() async throws {
		try await RealBudget.with { budget in
			let model = budget.workspace
			let before = try #require(await model.prepareActualExport())
			model.localSettings.setStatementPacket(.standard(), for: try budget.document, year: 2026)
			let after = try #require(await model.prepareActualExport())
			#expect(after.review.withNoteLines.count == before.review.withNoteLines.count + 1 && after.review.withNoteLines.starts(with: before.review.withNoteLines))
			#expect(after.review.withNoteLines.last?.contains("neither are app settings") == true)

			await model.movePacketsAndPinsIntoFile()
			let moved = try #require(await model.prepareActualExport()).review.withNoteLines
			#expect(!moved.contains { $0.contains("neither are app settings") })
			#expect(moved.contains { $0.contains("your statement packets") }, "\(moved)")
			#expect(model.alert == nil)
		}
	}

	@Test func aPlainActualBudgetGoesStraightToTheSavePanel() async throws {
		try await RealBudget.with("small") { budget in
			let export = try #require(await budget.workspace.prepareActualExport())
			#expect(ExportReview(export, name: "Export.zip") == nil, "\(export.review)")
		}
	}

	@Test func aReviewOfOneBudgetNeverExportsTheOneOpenedSince() async throws {
		try await RealBudget.with { budget in
			let model = budget.workspace
			let reviewed = try #require(await model.prepareActualExport())
			model.exportReview = ExportReview(reviewed, name: "Household.zip")
			await model.createBudget(Self.usd)
			#expect(model.exportReview == nil && model.alert == nil, "\(String(describing: model.alert)) \(String(describing: model.exportReview?.lines))")

			let destination = URL.temporaryDirectory.appending(path: "veritas-export-\(UUID().uuidString).zip")
			defer { try? FileManager.default.removeItem(at: destination) }
			await model.exportActualZip(to: destination, from: reviewed.session)
			#expect(!FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)))
			#expect(model.alert != nil, "it says so instead of doing nothing")
		}
	}

	@Test func aPreparedFileIsWrittenWhereTheUserChoseAndAFailureIsShown() async throws {
		try await RealBudget.with { budget in
			let file = try #require(await budget.workspace.prepareYnabExport())
			let folder = URL.temporaryDirectory.appending(path: "veritas-export-\(UUID().uuidString)", directoryHint: .isDirectory)
			try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
			defer { try? FileManager.default.removeItem(at: folder) }
			let destination = folder.appending(path: "out.zip")
			#expect(budget.workspace.write(file, to: destination))
			#expect(try Data(contentsOf: destination) == file.bytes)
			#expect(budget.workspace.alert == nil, "the losses were shown before saving, so nothing repeats them")

			let missing = folder.appending(path: "no/such/folder/out.zip")
			#expect(!budget.workspace.write(file, to: missing))
			#expect(budget.workspace.alert != nil)
		}
	}
}
