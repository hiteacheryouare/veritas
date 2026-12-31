import Foundation
import VeritasCore

/// Every place the sidebar, the Go menu and the command palette can take you.
public enum Screen: String, CaseIterable, Codable, Sendable {
	case budget
	case wallet
	case accounts
	case bills
	case automations
	case rules
	case goals
	case magicMoney
	case reports
	case netProfit
	case sankey
	case forecast
	case whatIfs
	case wrapped
	case statements
	case tax
	case settings

	public static let sections: [Screen] = [.budget, .wallet, .accounts, .bills, .automations, .goals, .reports, .forecast, .magicMoney]

	public var title: String {
		switch self {
		case .budget: "Budget"
		case .wallet: "Wallet"
		case .accounts: "Accounts"
		case .bills: "Bills"
		case .automations: "Automations"
		case .rules: "Rules"
		case .goals: "Goals"
		case .magicMoney: "Magic Money"
		case .reports: "Reports"
		case .netProfit: "Net profit"
		case .sankey: "Money flow"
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
		case .automations: [.rules]
		case .reports: [.netProfit, .sankey, .statements, .tax, .wrapped]
		case .forecast: [.whatIfs]
		default: []
		}
	}

	/// Other words that find the screen in Go to Anything.
	public var keywords: [String] {
		(section == self ? [] : [section.title]) + (self == .sankey ? ["Sankey"] : [])
	}

	public var section: Screen {
		Screen.sections.first { $0.pages.contains(self) } ?? self
	}

	/// The screens a switcher in the toolbar moves between, when this screen
	/// is one of several the sidebar doesn't list on their own. Empty otherwise.
	public var siblings: [Screen] {
		switch self {
		case .automations, .rules: [.automations, .rules]
		case .forecast, .whatIfs: [.forecast, .whatIfs]
		case .reports, .statements, .tax, .wrapped: [.reports, .statements, .tax, .wrapped]
		default: []
		}
	}

	/// What the switcher calls this page.
	public var siblingTitle: String {
		switch self {
		case .automations: "Scheduled"
		case .reports: "Dashboard"
		default: title
		}
	}

	private static let lastReportsTabKey = "reports.lastTab"

	/// Where opening a section lands: Reports goes to the tab last used, and
	/// every other section to its own page.
	public func opening(defaults: UserDefaults = AppPreferences.store) -> Screen {
		guard self == .reports, let tab = defaults.string(forKey: Self.lastReportsTabKey).flatMap(Screen.init(rawValue:)), siblings.contains(tab) else { return self }
		return tab
	}

	func rememberTab(defaults: UserDefaults) {
		if Screen.reports.siblings.contains(self) { defaults.set(rawValue, forKey: Self.lastReportsTabKey) }
	}

	/// ⌘1 to ⌘9.
	public var shortcutNumber: Int? {
		Screen.sections.firstIndex(of: self).map { $0 + 1 }
	}
}

/// A register over several accounts at once (ST-12).
public enum CombinedRegister: String, CaseIterable, Hashable, Sendable {
	case all
	case onBudget
	case offBudget

	public var title: String {
		switch self {
		case .all: "All accounts"
		case .onBudget: "On budget"
		case .offBudget: "Off budget"
		}
	}

	public var scope: RegisterScope {
		switch self {
		case .all: .all
		case .onBudget: .onBudget
		case .offBudget: .offBudget
		}
	}
}

public enum Destination: Hashable, Sendable {
	case screen(Screen)
	case account(id: String)
	case combined(CombinedRegister)
	case goal(id: String)
	/// A report opened full size. Net Profit and the Sankey keep their own screens.
	case report(ReportRef)

	/// Where a new window, or a budget opened after Close Budget, lands: Settings, Sidebar, Start on.
	public static var start: Destination {
		.screen(SidebarLayout.stored().start.opening())
	}

	public var section: Screen {
		switch self {
		case .screen(let screen): screen.section
		case .account, .combined: .accounts
		case .goal: .goals
		case .report: .reports
		}
	}

	/// Whether the sidebar's own row for `section` marks this destination.
	/// An account has a row of its own, so Accounts doesn't.
	public var marksSectionRow: Bool {
		switch self {
		case .account, .combined: false
		default: true
		}
	}
}

/// A plain string, so a window can keep its place in scene storage.
extension Destination: RawRepresentable {
	private static let accountPrefix = "account:"
	private static let combinedPrefix = "combined:"
	private static let goalPrefix = "goal:"
	private static let reportPrefix = "report:"

	public init?(rawValue: String) {
		if rawValue.hasPrefix(Self.accountPrefix) {
			let id = String(rawValue.dropFirst(Self.accountPrefix.count))
			guard !id.isEmpty else { return nil }
			self = .account(id: id)
		} else if rawValue.hasPrefix(Self.combinedPrefix) {
			guard let register = CombinedRegister(rawValue: String(rawValue.dropFirst(Self.combinedPrefix.count))) else { return nil }
			self = .combined(register)
		} else if rawValue.hasPrefix(Self.goalPrefix) {
			let id = String(rawValue.dropFirst(Self.goalPrefix.count))
			guard !id.isEmpty else { return nil }
			self = .goal(id: id)
		} else if rawValue.hasPrefix(Self.reportPrefix) {
			guard let report = ReportRef(rawValue: String(rawValue.dropFirst(Self.reportPrefix.count))), report.destination == .report(report) else { return nil }
			self = .report(report)
		} else if rawValue == "customReports" {
			// Custom reports were a page of their own before they moved to Reports.
			self = .screen(.reports)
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
		case .combined(let register): Self.combinedPrefix + register.rawValue
		case .goal(let id): Self.goalPrefix + id
		case .report(let report): Self.reportPrefix + report.rawValue
		}
	}
}
