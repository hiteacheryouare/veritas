import Foundation
import VeritasCore

/// The Monte Carlo card's one-off withdrawals, as Actual's editor offers
/// them (`MonteCarloLumpSums.tsx`). The core checks what is saved.
extension MonteCarloSettings {
	/// The plan's last simulated year is the one before the target age.
	public var lastAge: Double { targetAge - 1 }

	/// `createMonteCarloLumpSum`, a few years out so it lands inside the plan
	/// without sitting on the current year.
	public func newLumpSum(id: String = UUID().uuidString.lowercased()) -> MonteCarloLumpSum {
		MonteCarloLumpSum(
			id: id, name: "", age: min(lastAge, currentAge + 5), amount: 1_000_000, adjustsWithInflation: true,
			sourcePotId: nil, taxRate: 0, taxableFraction: 0
		)
	}

	/// Every pot but the surplus pot, which the order drains first anyway.
	public var sourceChoices: [(id: String, label: String)] {
		pots.indices.compactMap { index in
			pots[index].isSurplus ? nil : (pots[index].id, CardWords.potLabel(pots, index: index))
		}
	}

	/// The pot a lump sum is drawn from first, or `nil` when it follows the
	/// withdrawal order, which is also what the simulation does with a pot
	/// that's gone or is now the surplus pot.
	public func source(of lumpSum: MonteCarloLumpSum) -> MonteCarloPotChoice? {
		pots.first { $0.id == lumpSum.sourcePotId && !$0.isSurplus }
	}

	/// Why a lump sum won't be taken as set, worded for under its row.
	public func warning(for lumpSum: MonteCarloLumpSum) -> String? {
		if lumpSum.age < currentAge || lumpSum.age > lastAge {
			return CardWords.lumpSumOutsidePlan(age: lumpSum.age, currentAge: currentAge, lastAge: lastAge)
		}
		if let pot = source(of: lumpSum), let accessAge = pot.accessAge, accessAge > lumpSum.age {
			return CardWords.lumpSumSourceLocked(pot: pot.name.isEmpty ? nil : pot.name, accessAge: accessAge, age: lumpSum.age)
		}
		return nil
	}
}

/// One run of a Monte Carlo card, year by year, picked as Actual's report
/// page picks it: by percentile of the worst-first ranking.
@MainActor
@Observable
public final class MonteCarloRunModel {
	public let widgetID: String
	/// 0 is the worst run, 1 the best; Actual opens on the median.
	public var percentile = 0.5
	public private(set) var run: MonteCarloRun?

	@ObservationIgnored let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel, widgetID: String) {
		self.workspace = workspace
		self.widgetID = widgetID
	}

	public var words: MonteCarloRunWords? {
		run.map { MonteCarloRunWords(run: $0, format: workspace.format) }
	}

	public func load() async {
		let widgetID = widgetID
		let percentile = percentile
		guard let loaded = await workspace.report({ try await $0.monteCarloRun(widgetID, percentile: percentile) }) else { return }
		guard percentile == self.percentile else { return }
		run = loaded
	}
}
