import AppKit
import Foundation
import Testing
import Vision
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// The wall saved as one PNG, read back the way anyone it's shared with reads
/// it: as pixels. With Amounts and Names off, no amount the year's report
/// holds and no payee or goal name may be legible anywhere on it, in a budget
/// that writes 1,480.00 as a bare "1,480". Skipped, never passed, on a machine
/// where Vision can't read the wall's own title rendered the same way, such as
/// a CI image without its text models: there the picture's privacy is unproven.
@MainActor
struct WrappedWallPictureTests {
	@Test(.enabled("Vision reads text in a rendered wall on this machine") { await Self.visionReadsTheWall() })
	func theSavedWallShowsNoAmountOrNameUntilEachIsTurnedOn() async throws {
		try await withHiddenDecimalsBudget { workspace in
			let format = workspace.format
			try #require(format.hidesDecimals)
			let model = WrappedModel(workspace: workspace, year: 2026, today: "2026-12-05")
			await model.load()
			let report = try #require(model.report)
			model.showWall()
			let card = try #require(model.shareCard())
			try #require(card.isWall && !card.showsAmounts && !card.showsNames)

			let written = Self.writtenAmounts(report, format: format)
			let names = (report.topPayees.map(\.name) + report.reachedGoals.map(\.name)).filter { $0.count >= 4 }
			try #require(!written.isEmpty && !names.isEmpty)

			card.showsAmounts = true
			card.showsNames = true
			let shown = try Self.read(card)
			#expect(shown.contains { line in written.contains { Self.stands($0, in: line) } },
				"the picture with amounts on carries them legibly, so the reader can see figures this size: \(shown)")
			#expect(shown.contains { line in names.contains { line.contains($0) } },
				"the picture with names on carries them legibly: \(shown)")

			card.showsAmounts = false
			card.showsNames = false
			let hidden = try Self.read(card)
			#expect(hidden.count > 5, "the picture still reads as text: \(hidden)")
			for line in hidden {
				let leaked = written.filter { Self.stands($0, in: line) }
				#expect(leaked.isEmpty, "\(line) carries \(leaked)")
				#expect(line.firstMatch(of: /\d{1,3}(,\d{3})+(?![\d,]|%|\.\d+%)/) == nil, "\(line) has a grouped figure")
				for name in names {
					#expect(!line.contains(name), "\(line) names \(name)")
				}
			}
		}
	}

	/// Every amount of 10.00 or more in the report, in each form the budget writes one.
	private static func writtenAmounts(_ report: WrappedReport, format: MoneyFormat) -> Set<String> {
		let amounts = [report.totalIn, report.totalOut, report.net, report.debtPaydown, report.savings,
			report.netWorthStart, report.netWorthEnd, report.netWorthChange, report.otherCategories,
			report.otherGroups, report.otherPayees, report.biggestMonth?.total ?? 0, report.typicalMonth ?? 0]
			+ report.topCategories.map(\.total) + report.topGroups.map(\.total) + report.topPayees.map(\.total)
			+ report.months.map(\.total) + report.monthEnds.map(\.netWorth)
		return Set(amounts.filter { abs($0) >= 1_000 }.flatMap { amount in
			[amount, -amount].flatMap { [format.amount($0), format.currency($0), format.wholeCurrency($0)] }
		})
	}

	/// `figure` in `line` with no digit, separator or percent sign touching it.
	private static func stands(_ figure: String, in line: String) -> Bool {
		var rest = line[...]
		while let range = rest.range(of: figure) {
			let before = range.lowerBound == line.startIndex ? nil : line[line.index(before: range.lowerBound)]
			let after = range.upperBound == line.endIndex ? nil : line[range.upperBound]
			let touching: (Character?) -> Bool = { $0.map { $0.isNumber || ",.%".contains($0) } ?? false }
			if !touching(before) && !touching(after) { return true }
			rest = line[range.upperBound...]
		}
		return false
	}

	/// The saved PNG's text, as Vision reads it.
	private static func read(_ card: WrappedShareCard) throws -> [String] {
		try lines(in: try #require(WrappedExport.png(card)))
	}

	private static func lines(in png: Data) throws -> [String] {
		let image = try #require(NSBitmapImageRep(data: png)?.cgImage)
		let request = VNRecognizeTextRequest()
		request.recognitionLevel = .accurate
		request.usesLanguageCorrection = false
		try VNImageRequestHandler(cgImage: image).perform([request])
		return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
	}

	/// The control: an empty wall through the same renderer, whose title
	/// Vision must read before the test means anything.
	static func visionReadsTheWall() async -> Bool {
		await MainActor.run {
			guard let png = WrappedExport.png(of: WrappedExport.wall([], year: 2026, credit: "Household")),
				let lines = try? lines(in: png)
			else { return false }
			return lines.contains { $0.contains(WrappedWords.wallTitle(2026)) }
		}
	}

	private func withHiddenDecimalsBudget(_ body: (WorkspaceModel) async throws -> Void) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-wall-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
		let edited = try RealBudgets.actualZip(
			RealBudgets.fixture("all-features"),
			editedWith: "INSERT OR REPLACE INTO preferences (id, value) VALUES ('hideFraction', 'true');",
			in: budgets
		)
		await workspace.importActualZip(edited)
		try #require(workspace.phase == .open)
		do {
			try await body(workspace)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}
}
