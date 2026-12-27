import Foundation
import VeritasCore

public enum PacketChart: Codable, Hashable, Sendable {
	case dashboardCard(id: String, title: String)
	case sankey
}

public struct PacketPage: Codable, Identifiable, Equatable, Sendable {
	public enum Content: Codable, Equatable, Sendable {
		case preface(text: String)
		case statement(StatementKind)
		case custom(title: String, text: String)
		case chart(PacketChart)
	}

	public let id: String
	public var content: Content

	public init(id: String = UUID().uuidString, content: Content) {
		self.id = id
		self.content = content
	}

	public var title: String {
		switch content {
		case .preface: "Preface"
		case .statement(let kind): kind.documentTitle
		case .custom(let title, _): title.isEmpty ? "Untitled page" : title
		case .chart(.sankey): "Where the income went"
		case .chart(.dashboardCard(_, let title)): title
		}
	}

	public var text: String? {
		get {
			switch content {
			case .preface(let text), .custom(_, let text): text
			default: nil
			}
		}
		set {
			guard let newValue else { return }
			switch content {
			case .preface: content = .preface(text: newValue)
			case .custom(let title, _): content = .custom(title: title, text: newValue)
			default: break
			}
		}
	}
}

/// The pages of an exported statement packet, in order, between the cover and
/// the back page, and the notes under each statement. The budget keeps one for
/// each statement year.
public struct StatementPacket: Codable, Equatable, Sendable {
	public var pages: [PacketPage]
	/// Markdown, by `StatementKind.rawValue`.
	public var notes: [String: String]

	public init(pages: [PacketPage], notes: [String: String] = [:]) {
		self.pages = pages
		self.notes = notes
	}

	/// The four statements in the order they build on each other, as the set exports them.
	public static func standard() -> StatementPacket {
		StatementPacket(pages: [.incomeStatement, .ownersEquity, .balanceSheet, .cashFlow].map { PacketPage(content: .statement($0)) })
	}

	public func note(_ kind: StatementKind) -> String {
		notes[kind.rawValue] ?? ""
	}

	public mutating func setNote(_ text: String, for kind: StatementKind) {
		notes[kind.rawValue] = text.isEmpty ? nil : text
	}

	public var statements: [StatementKind] {
		pages.compactMap { if case .statement(let kind) = $0.content { kind } else { nil } }
	}

	public var missingStatements: [StatementKind] {
		StatementKind.allCases.filter { !statements.contains($0) }
	}

	public var hasPreface: Bool {
		pages.contains { if case .preface = $0.content { true } else { false } }
	}

	/// The preface goes first. Returns the page's id.
	@discardableResult
	public mutating func addPreface() -> String? {
		guard !hasPreface else { return nil }
		let page = PacketPage(content: .preface(text: ""))
		pages.insert(page, at: 0)
		return page.id
	}

	@discardableResult
	public mutating func addCustomPage() -> String {
		let page = PacketPage(content: .custom(title: "", text: ""))
		pages.append(page)
		return page.id
	}

	@discardableResult
	public mutating func add(statement kind: StatementKind) -> String? {
		guard !statements.contains(kind) else { return nil }
		let page = PacketPage(content: .statement(kind))
		pages.append(page)
		return page.id
	}

	@discardableResult
	public mutating func add(chart: PacketChart) -> String {
		let page = PacketPage(content: .chart(chart))
		pages.append(page)
		return page.id
	}

	public mutating func remove(_ id: String) {
		pages.removeAll { $0.id == id }
	}

	public mutating func movePages(fromOffsets source: IndexSet, toOffset destination: Int) {
		let moving = source.map { pages[$0] }
		let before = source.filter { $0 < destination }.count
		for index in source.reversed() { pages.remove(at: index) }
		pages.insert(contentsOf: moving, at: destination - before)
	}

	/// Puts the preface first, then the four statements in the standard order,
	/// then every other page as it was. No page and no text is lost.
	public mutating func resetLayout() {
		let prefaces = pages.filter { if case .preface = $0.content { true } else { false } }
		let statements = Self.standard().statements.map { kind in
			pages.first { $0.content == .statement(kind) } ?? PacketPage(content: .statement(kind))
		}
		let others = pages.filter {
			switch $0.content {
			case .preface, .statement: false
			default: true
			}
		}
		pages = prefaces + statements + others
	}

	public mutating func setText(_ text: String, ofPage id: String) {
		guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
		pages[index].text = text
	}

	public mutating func setTitle(_ title: String, ofPage id: String) {
		guard let index = pages.firstIndex(where: { $0.id == id }), case .custom(_, let text) = pages[index].content else { return }
		pages[index].content = .custom(title: title, text: text)
	}
}

/// A chart page's figures, read when the PDF is made.
public enum PacketChartContent: Sendable {
	case card(DashboardCard)
	case sankey(SankeyReport, period: String)
}

public struct PacketChartChoice: Identifiable, Hashable, Sendable {
	public let chart: PacketChart
	public let title: String
	public var id: PacketChart { chart }
}

/// The export sheet's packet for one statement year (R-REP-7): the saved layout and
/// text, edited in place and saved whenever the person pauses. One visit to the
/// sheet is one undo step.
@MainActor
@Observable
public final class StatementPacketModel {
	public let year: Int
	public var packet: StatementPacket {
		didSet {
			guard packet != oldValue else { return }
			guard workspace.openBudget == budget, !isUnread else { return }
			workspace.show(.packet(packet, year: year, visit: visit))
			saveSoon()
		}
	}
	public var selection: String?
	public private(set) var choices: [PacketChartChoice] = []
	public private(set) var hasLoadedChoices = false

	@ObservationIgnored private let workspace: WorkspaceModel
	@ObservationIgnored private let first: String
	@ObservationIgnored private let last: String
	@ObservationIgnored private let periodTitle: String
	@ObservationIgnored private let budget: UUID
	@ObservationIgnored private let visit = UUID()
	@ObservationIgnored private var saving: Task<Void, Never>?

	/// `first` and `last` are the days the packet's period and its charts cover.
	public init(workspace: WorkspaceModel, year: Int, first: String, last: String, periodTitle: String) {
		self.workspace = workspace
		self.year = year
		self.first = first
		self.last = last
		self.periodTitle = periodTitle
		budget = workspace.openBudget
		let packet = workspace.statementPacket(year: year) ?? .standard()
		self.packet = packet
		selection = packet.pages.first?.id
	}

	public var isReadOnly: Bool { workspace.readOnly != nil }

	/// A newer Veritas wrote this year's packet in a way this one can't read, so it stays as it is.
	public var isUnread: Bool { workspace.unreadPackets.contains(year) }

	/// The sheet is on screen, so a reload waits for it.
	public func sheetOpened() {
		workspace.isPacketSheetOpen = true
	}

	public func sheetClosed() async {
		await finish()
		workspace.isPacketSheetOpen = false
		await workspace.editingEnded()
	}

	private func saveSoon() {
		saving?.cancel()
		saving = Task { [weak self] in
			try? await Task.sleep(for: .seconds(1))
			if !Task.isCancelled { self?.save() }
		}
	}

	/// Saves what's been typed since the last pause.
	public func finish() async {
		saving?.cancel()
		save()
		await workspace.keptWrite?.value
	}

	private func save() {
		guard workspace.openBudget == budget else { return }
		workspace.write(.packet(year: year))
	}

	public func loadChoices() async {
		let dashboard = DashboardModel(workspace: workspace)
		await dashboard.load()
		let cards = dashboard.sheets.flatMap(\.cards).filter { card in
			if case .markdown = card.content { return false }
			return card.kind != nil
		}
		defer { hasLoadedChoices = true }
		choices = [PacketChartChoice(chart: .sankey, title: "Where the income went")]
			+ cards.map { card in
				PacketChartChoice(chart: .dashboardCard(id: card.id, title: card.title ?? card.kind?.title ?? card.rawKind), title: card.title ?? card.kind?.title ?? card.rawKind)
			}
	}

	/// A chart page whose dashboard card has been deleted prints nothing.
	public func isMissing(_ page: PacketPage) -> Bool {
		guard hasLoadedChoices, case .chart(.dashboardCard(let id, _)) = page.content else { return false }
		return !choices.contains { if case .dashboardCard(let other, _) = $0.chart { other == id } else { false } }
	}

	public func resetLayout() {
		packet.resetLayout()
	}

	public func addPreface() { select(mutate { $0.addPreface() }) }
	public func addCustomPage() { select(mutate { $0.addCustomPage() }) }
	public func add(statement kind: StatementKind) { select(mutate { $0.add(statement: kind) }) }
	public func add(chart: PacketChart) { select(mutate { $0.add(chart: chart) }) }

	public func remove(_ id: String) {
		let index = packet.pages.firstIndex { $0.id == id }
		packet.remove(id)
		if selection == id { selection = index.flatMap { packet.pages.indices.contains($0) ? packet.pages[$0].id : packet.pages.last?.id } ?? packet.pages.last?.id }
	}

	public func chartContents() async -> [String: PacketChartContent] {
		var contents: [String: PacketChartContent] = [:]
		let wanted = packet.pages.filter { if case .chart = $0.content { true } else { false } }
		guard !wanted.isEmpty else { return contents }
		let dashboard = DashboardModel(workspace: workspace)
		await dashboard.load()
		let cards = Dictionary(dashboard.sheets.flatMap(\.cards).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		for page in wanted {
			guard case .chart(let chart) = page.content else { continue }
			switch chart {
			case .dashboardCard(let id, _):
				if let card = cards[id] { contents[page.id] = .card(card) }
			case .sankey:
				let (first, last) = (first, last)
				if let report = await workspace.report({ try await $0.sankey(first: first, last: last) }) {
					contents[page.id] = .sankey(report, period: periodTitle)
				}
			}
		}
		return contents
	}

	private func mutate(_ change: (inout StatementPacket) -> String?) -> String? {
		var copy = packet
		let id = change(&copy)
		packet = copy
		return id
	}

	private func select(_ id: String?) {
		if let id { selection = id }
	}
}
