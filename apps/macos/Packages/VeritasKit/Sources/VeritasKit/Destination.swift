/// Every place the sidebar, the Go menu and the command palette can take you.
public enum Screen: String, CaseIterable, Codable, Sendable {
	case budget
	case accounts
	case bills
	case rules
	case goals
	case reports
	case netProfit
	case sankey
	case customReports
	case insights
	case forecast
	case whatIfs
	case wrapped
	case statements
	case tax
	case settings

	public static let sections: [Screen] = [.budget, .accounts, .bills, .goals, .reports, .insights]

	public var title: String {
		switch self {
		case .budget: "Budget"
		case .accounts: "Accounts"
		case .bills: "Bills"
		case .rules: "Rules"
		case .goals: "Goals"
		case .reports: "Reports"
		case .netProfit: "Net Profit"
		case .sankey: "Sankey"
		case .customReports: "Custom reports"
		case .insights: "Insights"
		case .forecast: "Forecast"
		case .whatIfs: "What-ifs"
		case .wrapped: "Wrapped"
		case .statements: "Statements"
		case .tax: "Tax"
		case .settings: "Settings"
		}
	}

	public var pages: [Screen] {
		switch self {
		case .bills: [.rules]
		case .reports: [.netProfit, .sankey, .customReports]
		case .insights: [.forecast, .whatIfs, .wrapped, .statements, .tax]
		default: []
		}
	}

	public var section: Screen {
		Screen.sections.first { $0.pages.contains(self) } ?? self
	}

	/// The screens a switcher in the toolbar moves between, when this screen
	/// is one of several the sidebar doesn't list on their own. Empty otherwise.
	public var siblings: [Screen] {
		switch self {
		case .bills, .rules: [.bills, .rules]
		case .forecast, .whatIfs, .wrapped, .statements, .tax: Screen.insights.pages
		default: []
		}
	}

	/// ⌘1 to ⌘6.
	public var shortcutNumber: Int? {
		Screen.sections.firstIndex(of: self).map { $0 + 1 }
	}
}

public enum Destination: Hashable, Sendable {
	case screen(Screen)
	case account(id: String)
	case goal(id: String)
	/// A report opened full size. Net Profit and the Sankey keep their own screens.
	case report(ReportRef)

	public static let start = Destination.screen(.budget)

	public var section: Screen {
		switch self {
		case .screen(let screen): screen.section
		case .account: .accounts
		case .goal: .goals
		case .report: .reports
		}
	}

	/// Whether the sidebar's own row for `section` marks this destination.
	/// An account has a row of its own, so Accounts doesn't.
	public var marksSectionRow: Bool {
		if case .account = self { false } else { true }
	}
}

/// A plain string, so a window can keep its place in scene storage.
extension Destination: RawRepresentable {
	private static let accountPrefix = "account:"
	private static let goalPrefix = "goal:"
	private static let reportPrefix = "report:"

	public init?(rawValue: String) {
		if rawValue.hasPrefix(Self.accountPrefix) {
			let id = String(rawValue.dropFirst(Self.accountPrefix.count))
			guard !id.isEmpty else { return nil }
			self = .account(id: id)
		} else if rawValue.hasPrefix(Self.goalPrefix) {
			let id = String(rawValue.dropFirst(Self.goalPrefix.count))
			guard !id.isEmpty else { return nil }
			self = .goal(id: id)
		} else if rawValue.hasPrefix(Self.reportPrefix) {
			guard let report = ReportRef(rawValue: String(rawValue.dropFirst(Self.reportPrefix.count))), report.destination == .report(report) else { return nil }
			self = .report(report)
		} else if let screen = Screen(rawValue: rawValue) {
			self = .screen(screen)
		} else {
			return nil
		}
	}

	public var rawValue: String {
		switch self {
		case .screen(let screen): screen.rawValue
		case .account(let id): Self.accountPrefix + id
		case .goal(let id): Self.goalPrefix + id
		case .report(let report): Self.reportPrefix + report.rawValue
		}
	}
}
