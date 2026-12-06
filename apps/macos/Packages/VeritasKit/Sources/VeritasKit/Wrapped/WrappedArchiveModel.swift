import Foundation
import VeritasCore
import Observation

/// The Wrapped page under Insights: the years on offer. December adds the
/// current year, year to date, above the finished ones; every other month
/// lists only finished years (`WrappedSeason`).
@MainActor
@Observable
public final class WrappedArchiveModel {
	public private(set) var season: WrappedSeason
	/// The years on offer, newest first.
	public private(set) var years: [Int32] = []
	public private(set) var isLoaded = false

	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored private let pinnedToday: String?

	public init(workspace: WorkspaceModel, today: String? = nil) {
		self.workspace = workspace
		pinnedToday = today
		season = WrappedSeason(today: today ?? WorkspaceModel.today())
	}

	/// Reads the clock again each time, so a page left open past midnight on
	/// November 30 offers the new year on its next load.
	public func load() async {
		season = WrappedSeason(today: pinnedToday ?? WorkspaceModel.today())
		let today = season.today
		guard let listed = await workspace.report({ try await $0.wrappedYears(today: today) }) else { return }
		years = season.offered(listed)
		isLoaded = true
	}

	/// The year to watch in December.
	public var currentYear: Int32? { season.openYear(in: years) }

	public var archived: [Int32] { years.filter(season.isArchived) }

	/// "2026 so far", "2025".
	public func title(_ year: Int32) -> String {
		season.isArchived(year) ? String(year) : "\(year) so far"
	}
}
