import Foundation
import Observation
import VeritasCore

public extension CardPeriod {
	var title: String { ReportCardWords.period(self) }
}

/// One of Veritas's cards opened as a report. Its period can change here without
/// changing the card's own.
@MainActor
@Observable
public final class CardReportModel {
	public private(set) var card: DashboardCard
	public private(set) var period: CardPeriod
	public private(set) var failure: LoadFailure?

	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored private let own: CardPeriod
	@ObservationIgnored private let thisMonth: Month

	public init(workspace: WorkspaceModel, card: DashboardCard, thisMonth: Month? = nil) {
		self.workspace = workspace
		self.card = card
		self.thisMonth = thisMonth ?? Month(date: WorkspaceModel.today()) ?? Month(year: 2026, month: 1)
		own = card.config.period ?? .thisMonth
		period = own
	}

	/// The usual periods, with the card's own first when it isn't one of them.
	public var periods: [CardPeriod] {
		let usual: [CardPeriod] = [.thisMonth, .month(month: thisMonth.adding(months: -1)), .lastMonths(count: 3), .lastMonths(count: 12), .thisYear, .year(year: DatePreferences.lastFullYear(in: thisMonth))]
		return usual.contains(own) ? usual : [own] + usual
	}

	public func choose(_ period: CardPeriod) async {
		self.period = period
		await load()
	}

	/// Only the answer to the period still on screen lands.
	public private(set) var loadsInFlight = 0
	public var isLoading: Bool { loadsInFlight > 0 }

	public func load() async {
		loadsInFlight += 1
		defer { loadsInFlight -= 1 }
		guard let kind = card.kind else { return }
		let asked = period
		let id = card.id
		var config = card.config
		config.period = asked
		let settings = config
		let today = WorkspaceModel.today()
		let answer = await workspace.attempt { try await $0.widgetPreview(id, kind: kind, config: settings, today: today) }
		guard asked == period, let answer else { return }
		switch answer {
		case .success(let drawn):
			card.content = drawn.content
			failure = nil
		case .failure(let error):
			failure = LoadFailure(error, loading: .card, after: failure)
		}
	}
}
