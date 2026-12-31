import Foundation
import Observation
import VeritasCore

/// The gallery's sidebar (design/layouts.md §17, Add Card gallery). Every built-in card has one home here besides Suggested.
public enum CardGroup: String, CaseIterable, Hashable, Sendable {
	case suggested, spending, inAndOut, accounts, billsAndGoals, lookingAhead, notesAndNumbers, reports

	public var kinds: [WidgetKind] {
		switch self {
		case .suggested: [.moneyWent, .netProfit, .debtPaydown, .bills, .goals]
		case .spending: [.moneyWent, .spending, .budgetAnalysis]
		case .inAndOut: [.netProfit, .cashFlow, .sankey, .calendar]
		case .accounts: [.debtPaydown, .netWorth, .ageOfMoney]
		case .billsAndGoals: [.bills, .goals]
		case .lookingAhead: [.balanceForecast, .crossover, .monteCarlo]
		case .notesAndNumbers: [.markdown, .summary, .formula]
		case .reports: []
		}
	}
}

/// A card the gallery offers: a kind, or one of the person's own reports.
public struct CardChoice: Identifiable, Hashable, Sendable {
	public let kind: WidgetKind
	public let report: CustomReportItem?

	public init(kind: WidgetKind, report: CustomReportItem? = nil) {
		self.kind = kind
		self.report = report
	}

	public var id: String { report.map { "report:\($0.id)" } ?? kind.rawValue }
	public var title: String { report?.name ?? kind.title }
	public var question: String { ReportCardWords.question(kind) }
	public var config: WidgetConfig? { report.map { .showing(report: $0.id) } }
}

/// What the gallery offers and the previews it has drawn, from this budget.
@MainActor
@Observable
public final class CardGalleryModel: Identifiable {
	public enum Preview {
		case drawn(DashboardCard)
		case failed(LoadFailure)
	}

	public let id = UUID()
	public var group = CardGroup.suggested
	public var query = ""
	public var selection: String?
	public private(set) var previews: [String: Preview] = [:]

	/// The kinds and reports the page already has.
	private let present: Set<String>
	private let reports: [CustomReportItem]
	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored private var drawing: Set<String> = []

	public init(workspace: WorkspaceModel, sheet: DashboardSheet, reports: [CustomReportItem]) {
		self.workspace = workspace
		self.reports = reports.filter { !$0.hidden }
		present = Set(sheet.cards.compactMap { card in
			card.config.reportId.map { "report:\($0)" } ?? card.kind?.rawValue
		})
		selection = choices.first?.id
	}

	public var format: MoneyFormat { workspace.format }

	public var groups: [CardGroup] {
		CardGroup.allCases.filter { $0 != .reports || !reports.isEmpty }
	}

	public var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

	public var choices: [CardChoice] {
		isSearching ? matches : choices(in: group)
	}

	private func choices(in group: CardGroup) -> [CardChoice] {
		group == .reports ? reports.map { CardChoice(kind: .customReport, report: $0) } : group.kinds.map { CardChoice(kind: $0) }
	}

	private var matches: [CardChoice] {
		let words = query.trimmingCharacters(in: .whitespaces)
		var seen: Set<String> = []
		return groups.flatMap(choices(in:)).filter { choice in
			(choice.title.localizedStandardContains(words) || choice.question.localizedStandardContains(words)) && seen.insert(choice.id).inserted
		}
	}

	public var chosen: CardChoice? { choices.first { $0.id == selection } }

	public func isPresent(_ choice: CardChoice) -> Bool { present.contains(choice.id) }

	/// A selection the list no longer shows moves to its first card.
	public func settleSelection() {
		if chosen == nil { selection = choices.first?.id }
	}

	/// ←, →, ↑ and ↓ between tiles, `columns` to a row.
	public func moveSelection(by step: Int) {
		let choices = choices
		guard !choices.isEmpty else { return }
		guard let index = choices.firstIndex(where: { $0.id == selection }) else {
			selection = choices.first?.id
			return
		}
		if choices.indices.contains(index + step) { selection = choices[index + step].id }
	}

	/// Tiles ask as they scroll in, and two are worked out at a time.
	public func draw(_ choice: CardChoice) async {
		guard previews[choice.id] == nil, drawing.insert(choice.id).inserted else { return }
		defer { drawing.remove(choice.id) }
		await gate.enter()
		defer { gate.leave() }
		guard !Task.isCancelled else { return }
		await read(choice)
	}

	public func retry(_ choice: CardChoice) async {
		await read(choice)
	}

	private func read(_ choice: CardChoice) async {
		let kind = choice.kind
		let config = choice.config
		let today = WorkspaceModel.today()
		let previous: LoadFailure? = if case .failed(let failure)? = previews[choice.id] { failure } else { nil }
		switch await workspace.attempt({ try await $0.widgetPreview(nil, kind: kind, config: config, today: today) }) {
		case .success(let card)?: previews[choice.id] = .drawn(card)
		case .failure(let error)?: previews[choice.id] = .failed(LoadFailure(error, loading: .card, after: previous))
		case nil: break
		}
	}

	@ObservationIgnored private let gate = Gate(room: 2)

	@MainActor
	private final class Gate {
		private var room: Int
		private var waiting: [CheckedContinuation<Void, Never>] = []

		init(room: Int) { self.room = room }

		func enter() async {
			if room > 0 { room -= 1; return }
			await withCheckedContinuation { waiting.append($0) }
		}

		func leave() {
			if waiting.isEmpty { room += 1 } else { waiting.removeFirst().resume() }
		}
	}
}
