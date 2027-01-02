import Foundation
import Observation
import VeritasCore

/// The Tax summary screen (R-REP-8, docs/finance/tax-buckets.md): one calendar
/// year's buckets, the rows behind each, the rows whose tags conflict, and the
/// two TAX-5 CSVs exactly as the core writes them.
@MainActor
@Observable
public final class TaxSummaryModel {
	public enum Export: CaseIterable, Hashable, Sendable {
		case summary
		case detail
	}

	public private(set) var year: Int32
	public private(set) var summary: TaxSummary?
	/// The statements' entity name, which the PDF's header uses too (ST-3).
	public private(set) var entity: StatementEntity?
	public var expanded: Set<TaxBucket> = []
	public private(set) var failure: LoadFailure?
	/// The year on show has its figures, not the ones from the year before it.
	public var hasLoaded: Bool { summary?.year == year && entity != nil }

	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored public let thisYear: Int32

	public init(workspace: WorkspaceModel, thisYear: Int32? = nil) {
		self.workspace = workspace
		let year = thisYear ?? Month(date: WorkspaceModel.today())?.year ?? 2026
		self.thisYear = year
		self.year = year
	}

	public var format: MoneyFormat { workspace.format }

	/// This year and the nine before it, newest first.
	public var years: [Int32] { Array((thisYear - 9)...thisYear).reversed() }
	public var canGoForward: Bool { year < thisYear }

	public private(set) var loadsInFlight = 0
	public var isLoading: Bool { loadsInFlight > 0 }

	public func load() async {
		loadsInFlight += 1
		defer { loadsInFlight -= 1 }
		let year = year
		let answer = await workspace.attempt { session in
			(try await session.statementEntity(), try await session.taxSummary(year: year))
		}
		guard let answer, year == self.year else { return }
		switch answer {
		case .success(let loaded):
			(entity, summary) = loaded
			failure = nil
		case .failure(let error):
			failure = LoadFailure(error, loading: .tax, after: failure)
		}
	}

	public func choose(_ year: Int32) async {
		guard year != self.year else { return }
		self.year = year
		expanded = []
		await load()
	}

	public func previous() async {
		await choose(year - 1)
	}

	public func next() async {
		guard canGoForward else { return }
		await choose(year + 1)
	}

	public func toggle(_ bucket: TaxBucket) {
		if expanded.contains(bucket) { expanded.remove(bucket) } else { expanded.insert(bucket) }
	}

	public var buckets: [TaxBucketTotal] { summary?.buckets ?? [] }

	/// The core's detail rows for one bucket, in the core's order.
	public func rows(in bucket: TaxBucket) -> [TaxDetailRow] {
		summary?.detail.filter { $0.bucket == bucket } ?? []
	}

	public var words: InterestWords { InterestWords(workspace) }

	/// Interest nobody has answered yet, which no bucket counts (INT-10.7).
	public var waitingLine: (text: String, link: String, accountID: String?)? {
		guard let waiting = summary?.waitingInterest, let first = waiting.first else { return nil }
		guard waiting.count > 1 else {
			return (InterestWords.waitingInTax(first.date, account: first.accountName), InterestWords.showIt, first.accountId)
		}
		let accounts = Set(waiting.map(\.accountId)).count
		return accounts == 1
			? (InterestWords.waitingInTax(waiting.count, account: first.accountName), InterestWords.showThem, first.accountId)
			: (InterestWords.waitingInTax(waiting.count, accounts: accounts), InterestWords.showThem, nil)
	}

	public func showWaiting() {
		guard let line = waitingLine else { return }
		workspace.go(to: line.accountID.map { .account(id: $0) } ?? .screen(.accounts), arrival: .drill)
	}

	public var hasDetails: Bool { summary.map { !$0.offBudgetInterest.isEmpty || $0.paidAddedInterest } ?? false }

	/// TAX-3.3's "Needs a decision" rows: tags that name two or more buckets.
	public var conflicts: [TaxDetailRow] {
		summary?.detail.filter { $0.bucket == nil } ?? []
	}

	/// TAX-5's file names, `veritas-tax-summary-2026.csv`.
	public func fileName(_ export: Export) -> String {
		let year = summary?.year ?? year
		switch export {
		case .summary: return "veritas-tax-summary-\(year).csv"
		case .detail: return "veritas-tax-detail-\(year).csv"
		}
	}

	/// The PDF's words, once the summary and the entity name have loaded.
	public var document: TaxDocument? {
		guard let summary, let entity else { return nil }
		return TaxDocument(summary: summary, entity: entity.name, currencyCode: workspace.overview?.currencyCode, format: format)
	}

	public func csv(_ export: Export) -> String? {
		guard let summary else { return nil }
		switch export {
		case .summary: return summary.summaryCsv
		case .detail: return summary.detailCsv
		}
	}

	/// Writes the core's CSV to `url` unchanged. A failed write is shown as an alert.
	@discardableResult
	public func export(_ export: Export, to url: URL) -> Bool {
		guard let csv = csv(export) else { return false }
		do {
			try Self.write(csv, to: url)
			workspace.working.show(WorkingJobs.Saved(url))
			return true
		} catch {
			workspace.present(FfiError.Io(message: error.localizedDescription), during: .export)
			return false
		}
	}

	public nonisolated static func write(_ csv: String, to url: URL) throws {
		try Data(csv.utf8).write(to: url, options: .atomic)
	}
}
