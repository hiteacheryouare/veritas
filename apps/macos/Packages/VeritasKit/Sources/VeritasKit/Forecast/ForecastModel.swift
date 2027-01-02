import Foundation
import Observation
import VeritasCore

/// The Forecast screen (R-FC-1, R-FC-2, R-FC-4, design/mockups/forecast.html): net
/// worth over the next 13 months with the baseline and up to 3 what-ifs, the
/// four horizons with their bands, goal ETAs and the lists behind the forecast.
/// Every figure is the core's.
@MainActor
@Observable
public final class ForecastModel {
	public nonisolated static let horizons: [UInt32] = [3, 6, 10, 12]
	public nonisolated static let maxCompared = 3

	public private(set) var forecast: Forecast?
	public private(set) var failure: LoadFailure?
	/// VAL-7.2: "The forecast assumes no gain or loss…", when the budget has a valued account.
	public private(set) var assetValueNote: String?
	public private(set) var scenarios: [ScenarioSummary] = []
	public var horizon: UInt32 = 12

	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored private let clock: @Sendable () -> String
	@ObservationIgnored private var loadGeneration = 0

	/// `today` is read each time it's used, so a screen left open past
	/// midnight loads as of the new day. Tests pass a fixed clock.
	public init(workspace: WorkspaceModel, today: @escaping @Sendable () -> String = { WorkspaceModel.today() }) {
		self.workspace = workspace
		clock = today
	}

	public var today: String { clock() }

	public var format: MoneyFormat { workspace.format }
	public var isReadOnly: Bool { workspace.readOnly != nil }
	public var compared: [String] { workspace.comparedScenarios }

	public private(set) var loadsInFlight = 0
	public var isLoading: Bool { loadsInFlight > 0 }

	public func load() async {
		loadsInFlight += 1
		defer { loadsInFlight -= 1 }
		loadGeneration += 1
		let generation = loadGeneration
		let today = today
		let answer = await workspace.attempt { try await $0.scenarios(today: today) }
		guard let answer, generation == loadGeneration else { return }
		guard case .success(let scenarios) = answer else {
			if case .failure(let error) = answer { failure = LoadFailure(error, loading: .forecast, after: failure) }
			return
		}
		self.scenarios = scenarios
		let ids = workspace.comparedScenarios.filter { id in scenarios.contains { $0.id == id } }
		if ids != workspace.comparedScenarios { workspace.comparedScenarios = ids }
		let loaded = await workspace.attempt { session in
			async let forecast = session.forecast(today: today, scenarioIDs: ids)
			async let notes = session.assetValueNotes(today: today)
			return try await (forecast, notes)
		}
		guard let loaded, generation == loadGeneration else { return }
		switch loaded {
		case .success(let loaded):
			forecast = loaded.0
			assetValueNote = loaded.1.forecastNote
			failure = nil
		case .failure(let error):
			failure = LoadFailure(error, loading: .forecast, after: failure)
		}
	}

	// MARK: Projections

	/// The baseline first, then each compared what-if in the order chosen.
	public var projections: [ForecastProjection] {
		guard let forecast else { return [] }
		return [forecast.baseline] + forecast.scenarios
	}

	public func point(_ projection: ForecastProjection, at months: UInt32? = nil) -> ForecastHorizon? {
		projection.horizons.first { $0.months == (months ?? horizon) }
	}

	public var selected: ForecastHorizon? {
		forecast.flatMap { point($0.baseline) }
	}

	/// The baseline's lowest month up to the horizon, `nil` when that's the
	/// horizon itself or net worth never dips under today's.
	public var lowest: ForecastMonth? {
		guard let forecast, let selected,
			let low = forecast.baseline.months.filter({ $0.month <= selected.month }).min(by: { $0.netWorth < $1.netWorth }),
			low.month < selected.month, low.netWorth < forecast.netWorthToday
		else { return nil }
		return low
	}

	/// The first month the baseline ends below zero, when today isn't.
	public var belowZero: ForecastMonth? {
		guard let forecast, let selected, forecast.netWorthToday >= 0 else { return nil }
		return forecast.baseline.months.first { $0.month <= selected.month && $0.netWorth < 0 }
	}

	// MARK: Compare

	public func isCompared(_ id: String) -> Bool {
		compared.contains(id)
	}

	public var canCompareMore: Bool {
		compared.count < Self.maxCompared
	}

	/// What-ifs that aren't in the compare, in the order they were made.
	public var notCompared: [ScenarioSummary] {
		scenarios.filter { !isCompared($0.id) }
	}

	/// The screen reloads when the compare changes, as it does after a change.
	public func setCompared(_ id: String, _ isOn: Bool) {
		workspace.setCompared(id, isOn)
	}

	// MARK: Goals

	/// One goal's baseline ETA line and, for each compared what-if whose line
	/// differs, that what-if's.
	public struct GoalRow: Identifiable, Hashable, Sendable {
		public struct WhatIf: Hashable, Sendable {
			/// 0 for the first compared what-if.
			public let index: Int
			public let name: String
			public let text: String
		}

		public let id: String
		public let name: String
		public let text: String
		public let onTrack: Bool?
		public let whatIfs: [WhatIf]
	}

	public var goalRows: [GoalRow] {
		guard let forecast else { return [] }
		return forecast.baseline.goalEtas.map { eta in
			let whatIfs = forecast.scenarios.enumerated().compactMap { index, projection -> GoalRow.WhatIf? in
				guard let other = projection.goalEtas.first(where: { $0.goalId == eta.goalId }), other.text != eta.text else { return nil }
				return GoalRow.WhatIf(index: index, name: projection.name, text: other.text)
			}
			return GoalRow(id: eta.goalId, name: eta.name, text: eta.text, onTrack: eta.onTrack, whatIfs: whatIfs)
		}
	}
}

public extension WorkspaceModel {
	/// Adds a what-if to the compare, up to `ForecastModel.maxCompared`, or takes it out.
	func setCompared(_ id: String, _ isOn: Bool) {
		if isOn {
			guard !comparedScenarios.contains(id), comparedScenarios.count < ForecastModel.maxCompared else { return }
			comparedScenarios.append(id)
		} else {
			comparedScenarios.removeAll { $0 == id }
		}
	}
}
