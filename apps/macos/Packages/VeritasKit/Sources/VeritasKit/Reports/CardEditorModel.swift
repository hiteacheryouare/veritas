import Foundation
import Observation
import VeritasCore

/// RC-1.2's five periods, before a month, a year or a count is chosen.
public enum PeriodForm: String, CaseIterable, Hashable, Sendable {
	case thisMonth, month, lastMonths, thisYear, year

	public init(_ period: CardPeriod) {
		self = switch period {
		case .thisMonth: .thisMonth
		case .month: .month
		case .lastMonths: .lastMonths
		case .thisYear: .thisYear
		case .year: .year
		}
	}
}

public extension CardPeriod {
	/// What a form starts at when it's picked.
	static func starting(_ form: PeriodForm, thisMonth: Month) -> CardPeriod {
		switch form {
		case .thisMonth: .thisMonth
		case .month: .month(month: thisMonth.adding(months: -1))
		case .lastMonths: .lastMonths(count: 3)
		case .thisYear: .thisYear
		case .year: .year(year: DatePreferences.lastFullYear(in: thisMonth))
		}
	}
}

/// One card's settings and the card they draw, for the editor (design/layouts.md §17,
/// Card editor). Nothing is written until `save`.
@MainActor
@Observable
public final class CardEditorModel: Identifiable {
	public enum Target: Hashable, Sendable {
		/// A card on a page.
		case saved(id: String)
		/// A card the gallery is about to add.
		case new
	}

	public let id = UUID()
	public let target: Target
	public let kind: WidgetKind
	/// The card's frame on the page, which the preview is drawn at.
	public let size: (width: Int64, height: Int64)
	public var config: WidgetConfig {
		didSet { if config != oldValue { refusal = nil } }
	}
	/// The last card that drew, kept while the next one is worked out.
	public private(set) var preview: DashboardCard?
	public private(set) var failure: LoadFailure?
	/// Why these settings can't be drawn, in the core's words.
	public private(set) var problem: String?
	/// Why the last save was refused, until it's tried again or a setting changes.
	public private(set) var refusal: String?
	public private(set) var dates: CardDates?
	public private(set) var isSaving = false
	public private(set) var names = BudgetNames.empty

	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored private let opened: WidgetConfig
	@ObservationIgnored private var defaults: WidgetConfig?

	public init(workspace: WorkspaceModel, card: DashboardCard, kind: WidgetKind, target: Target? = nil) {
		self.workspace = workspace
		self.kind = kind
		self.target = target ?? .saved(id: card.id)
		size = (card.width, card.height)
		config = card.config
		opened = card.config
		preview = card
	}

	public var format: MoneyFormat { workspace.format }
	public var numberStyle: NumberStyle { workspace.numberStyle }
	public var isNew: Bool { target == .new }
	public var hasChanges: Bool { config != opened }
	public var canSave: Bool { (isNew || hasChanges) && problem == nil }
	public var controls: WidgetControls? { preview?.controls }
	public var savedName: String { opened.name.flatMap { $0.isEmpty ? nil : $0 } ?? kind.title }
	public var canReset: Bool { defaults.map { $0 != config } ?? false }

	private var widgetID: String? {
		if case .saved(let id) = target { id } else { nil }
	}

	public func load() async {
		names = await workspace.budgetNames()
		let kind = kind
		let today = WorkspaceModel.today()
		if case .success(let card)? = await workspace.attempt({ try await $0.widgetPreview(nil, kind: kind, config: nil, today: today) }) {
			defaults = card.config
		}
	}

	/// The card's settings as a new one of its kind has them.
	public func reset() {
		if let defaults { config = defaults }
	}

	/// Only the answer to the settings still on screen lands.
	public func refresh() async {
		let asked = config
		let kind = kind
		let id = widgetID
		let today = WorkspaceModel.today()
		let answer = await workspace.attempt { try await $0.widgetPreview(id, kind: kind, config: asked, today: today) }
		guard asked == config, let answer else { return }
		switch answer {
		case .success(let card):
			preview = card
			failure = nil
			problem = nil
		case .failure(FfiError.Invalid(let message)):
			failure = nil
			problem = message
		case .failure(let error):
			problem = nil
			failure = LoadFailure(error, loading: .card, after: failure)
		}
		await readDates(asked)
	}

	private func readDates(_ asked: WidgetConfig) async {
		guard kind.hasPeriod else { return }
		let period = asked.period ?? .thisMonth
		let today = WorkspaceModel.today()
		let answer = await workspace.attempt { try await $0.cardDates(period, today: today) }
		guard asked == config else { return }
		if case .success(let read)? = answer { dates = read } else { dates = nil }
	}

	/// Saves a card already on a page. A new one is added by the page it goes on.
	public func save() async -> Bool {
		guard case .saved(let id) = target, !isSaving else { return false }
		isSaving = true
		defer { isSaving = false }
		refusal = nil
		let config = config
		return await workspace.change({ try await $0.setWidgetConfig(id, config) }, inline: { refusal = $0 }) != nil
	}
}
