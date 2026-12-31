import Foundation

/// A report that can be opened full size, or pinned.
public enum ReportRef: Hashable, Codable, Sendable {
	case netProfit
	case sankey
	case standard(StandardReport)
	case custom(id: String)
	/// A widget on a dashboard, by its id.
	case card(id: String)

	/// Where opening it goes. Net Profit and the Sankey have screens of their own.
	public var destination: Destination {
		switch self {
		case .netProfit: .screen(.netProfit)
		case .sankey: .screen(.sankey)
		default: .report(self)
		}
	}

	/// A plain string, so a window can keep its place in scene storage.
	public init?(rawValue: String) {
		let parts = rawValue.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
		switch (parts.first, parts.count > 1 ? parts[1] : nil) {
		case ("netProfit", nil): self = .netProfit
		case ("sankey", nil): self = .sankey
		case ("standard", let raw?): guard let standard = StandardReport(rawValue: raw) else { return nil }; self = .standard(standard)
		case ("custom", let id?) where !id.isEmpty: self = .custom(id: id)
		case ("card", let id?) where !id.isEmpty: self = .card(id: id)
		default: return nil
		}
	}

	public var rawValue: String {
		switch self {
		case .netProfit: "netProfit"
		case .sankey: "sankey"
		case .standard(let report): "standard:\(report.rawValue)"
		case .custom(let id): "custom:\(id)"
		case .card(let id): "card:\(id)"
		}
	}
}

/// Something pinned to the sidebar: a report, an account or a goal.
public enum Pin: Hashable, Codable, Sendable {
	case report(ReportRef)
	case account(id: String)
	case goal(id: String)

	/// How the budget keeps it.
	public init?(rawValue: String) {
		let parts = rawValue.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
		guard parts.count == 2, !parts[1].isEmpty else { return nil }
		switch parts[0] {
		case "report": guard let report = ReportRef(rawValue: parts[1]) else { return nil }; self = .report(report)
		case "account": self = .account(id: parts[1])
		case "goal": self = .goal(id: parts[1])
		default: return nil
		}
	}

	public var rawValue: String {
		switch self {
		case .report(let report): "report:\(report.rawValue)"
		case .account(let id): "account:\(id)"
		case .goal(let id): "goal:\(id)"
		}
	}

	public var destination: Destination {
		switch self {
		case .report(let report): report.destination
		case .account(let id): .account(id: id)
		case .goal(let id): .goal(id: id)
		}
	}
}

/// A pin with the name the sidebar shows for it now.
public struct PinnedItem: Hashable, Identifiable, Sendable {
	public let pin: Pin
	public let title: String

	public var id: Pin { pin }
}

public extension ReportRef {
	/// The pin for a widget: a custom report's card pins the report itself, so
	/// the pin follows it whether or not a dashboard shows it.
	static func pinned(card: DashboardCard) -> ReportRef {
		if case .customReport = card.content, let id = card.config.reportId, !id.isEmpty {
			return .custom(id: id)
		}
		return .card(id: card.id)
	}
}

public extension LocalBudgetSettings {
	func pins(for budget: URL) -> [Pin] { [] }
	func setPins(_ pins: [Pin], for budget: URL) {}
}

extension WorkspaceModel {
	public func isPinned(_ pin: Pin) -> Bool {
		pins.contains(pin)
	}

	/// "Pin to Sidebar" and "Unpin". A new pin goes last.
	public func togglePin(_ pin: Pin) {
		guard readOnly == nil else { return }
		if let index = pins.firstIndex(of: pin) {
			pins.remove(at: index)
		} else {
			pins.append(pin)
		}
		savePins()
	}

	/// Puts the pins that are shown in `order`, keeping any that can't be
	/// shown now (a deleted goal) after them, in case the thing comes back.
	public func reorderPins(_ order: [Pin]) {
		guard readOnly == nil else { return }
		let rest = pins.filter { !order.contains($0) }
		pins = order + rest
		savePins()
	}

	/// "Move Up" and "Move Down": swaps `pin` with its neighbour among the pins shown.
	public func movePin(_ pin: Pin, by offset: Int, among shown: [Pin]) {
		var order = shown
		guard let from = order.firstIndex(of: pin), order.indices.contains(from + offset) else { return }
		order.swapAt(from, from + offset)
		reorderPins(order)
	}

	/// What the Pinned section lists: each pin's current name, in pin order.
	/// A pin whose report, account or goal can't be found is left out of the
	/// list, and stays pinned in case it comes back.
	public func pinnedItems() async -> [PinnedItem] {
		guard !pins.isEmpty else { return [] }
		let wants = { (matches: (Pin) -> Bool) in self.pins.contains(where: matches) }
		let goalNames = wants({ if case .goal = $0 { true } else { false } })
			? Dictionary((await goals()).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) : [:]
		let reportNames = wants({ if case .report(.custom) = $0 { true } else { false } })
			? Dictionary((await report { try await $0.customReports() } ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) : [:]
		let cardTitles = wants({ if case .report(.card) = $0 { true } else { false } })
			? await cardTitleIndex() : [:]
		return pins.compactMap { pin in
			let title: String? = switch pin {
			case .account(let id): overview?.accounts.first { $0.id == id }?.name
			case .goal(let id): goalNames[id]
			case .report(.netProfit): Screen.netProfit.title
			case .report(.sankey): Screen.sankey.title
			case .report(.standard(let standard)): standard.title
			case .report(.custom(let id)): reportNames[id]
			case .report(.card(let id)): cardTitles[id]
			}
			return title.map { PinnedItem(pin: pin, title: $0) }
		}
	}

	/// The dashboard has loaded, so its card titles are current.
	func noteCardTitles(_ sheets: [DashboardSheet]) {
		let titles = Dictionary(
			sheets.flatMap(\.cards).map { ($0.id, $0.title ?? $0.rawKind) },
			uniquingKeysWith: { first, _ in first }
		)
		if titles != cardTitles {
			cardTitles = titles
			cardTitlesRevision += 1
		}
		cardTitlesLoaded = true
	}

	/// An undo, a redo or a change from elsewhere may have renamed or removed a
	/// card, so the next naming reads the core again.
	func invalidateCardTitles() {
		cardTitlesLoaded = false
		cardTitlesRevision += 1
	}

	/// Read from the core once per open budget, until the dashboard loads and
	/// keeps them current.
	private func cardTitleIndex() async -> [String: String] {
		if !cardTitlesLoaded {
			let today = Self.today()
			if let sheets = await report({ try await $0.dashboardSheets(today: today) }) {
				noteCardTitles(sheets)
			}
		}
		return cardTitles
	}
}
