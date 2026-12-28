import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

@MainActor
@Suite(.serialized)
struct AppPreferencesTests {
	private func freshDefaults() -> UserDefaults {
		let name = TestDefaults.suite("app-preferences-tests")
		let defaults = UserDefaults(suiteName: name)!
		defaults.removePersistentDomain(forName: name)
		return defaults
	}

	// MARK: Sidebar

	@Test func aHiddenReorderedSidebarSurvivesSavingAndReading() {
		let defaults = freshDefaults()
		var layout = SidebarLayout()
		for _ in 0..<4 { layout.move(.goals, by: -1) }
		layout.setHidden(.forecast, true)
		layout.startScreen = .accounts
		layout.save(to: defaults)
		let read = SidebarLayout.stored(in: defaults)
		#expect(read.order == [.budget, .goals, .wallet, .accounts, .bills, .automations, .reports, .forecast, .magicMoney])
		#expect(read.visible == [.budget, .goals, .wallet, .accounts, .bills, .automations, .reports, .magicMoney])
		#expect(read.startScreen == .accounts)
	}

	@Test func theLastVisibleSectionCantBeHidden() {
		var layout = SidebarLayout()
		for screen in Screen.sections { layout.setHidden(screen, true) }
		#expect(layout.visible.count == 1)
		#expect(layout.visible == [.magicMoney], "every section but the last went")
	}

	@Test func storedTextWithUnknownOrMissingSectionsStillListsEverySection() {
		let layout = SidebarLayout(order: "bills,nonsense,bills,budget", hidden: "rules,goals", startScreen: "settings")
		#expect(layout.order == [.bills, .budget, .wallet, .accounts, .automations, .goals, .reports, .forecast, .magicMoney])
		#expect(layout.hidden == [.goals], "a page that isn't a section can't be hidden")
		#expect(layout.startScreen == .budget, "Settings can't be a start screen")
	}

	@Test func theWalletComesInAfterBudgetForSomeoneWithTheirOwnOrder() {
		let layout = SidebarLayout(order: "goals,forecast,budget,magicMoney,accounts,bills,automations,reports", hidden: "bills", startScreen: "")
		#expect(layout.order == [.goals, .forecast, .budget, .wallet, .magicMoney, .accounts, .bills, .automations, .reports])
		#expect(layout.hidden == [.bills])
	}

	@Test func movingPastEitherEndDoesNothing() {
		var layout = SidebarLayout()
		#expect(!layout.canMove(.budget, by: -1))
		layout.move(.budget, by: -1)
		layout.move(.magicMoney, by: 1)
		#expect(layout.order == Screen.sections)
	}

	// MARK: Budget

	@Test func theBudgetOpensOnTheLastViewedMonthOnlyWhenAsked() {
		let defaults = freshDefaults()
		let now = Month(year: 2026, month: 12)
		BudgetPreferences.rememberViewed(Month(year: 2026, month: 9), defaults: defaults)
		#expect(BudgetPreferences.openingMonth(defaults: defaults, current: now) == now, "this month by default")
		defaults.set(BudgetPreferences.DefaultMonth.lastViewed.rawValue, forKey: BudgetPreferences.defaultMonthKey)
		#expect(BudgetPreferences.openingMonth(defaults: defaults, current: now) == Month(year: 2026, month: 9))
		defaults.removeObject(forKey: BudgetPreferences.lastViewedMonthKey)
		#expect(BudgetPreferences.openingMonth(defaults: defaults, current: now) == now, "nothing viewed yet")
	}

	// MARK: Dates

	@Test func eachDateFormatWritesTheSameDayItsOwnWay() {
		#expect(DatePreferences.Format.monthDayYear.text(year: 2026, month: 3, day: 4, withYear: true) == "03/04/2026")
		#expect(DatePreferences.Format.dayMonthYear.text(year: 2026, month: 3, day: 4, withYear: true) == "04/03/2026")
		#expect(DatePreferences.Format.yearMonthDay.text(year: 2026, month: 3, day: 4, withYear: false) == "2026-03-04", "ISO always keeps its year")
		#expect(DatePreferences.Format.monthDayYear.text(year: 2026, month: 3, day: 4, withYear: false) == "03/04")
	}

	@Test func likeTheSystemWritesTheCoresDateInABuddhistOrJapaneseCalendar() {
		func calendar(_ identifier: Calendar.Identifier) -> Calendar {
			var calendar = Calendar(identifier: identifier)
			calendar.locale = Locale(identifier: "en_US")
			calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
			return calendar
		}
		let buddhist = DatePreferences.Format.system.text(year: 2026, month: 12, day: 16, withYear: true, calendar: calendar(.buddhist))
		#expect(buddhist.contains("2569") && buddhist.contains("16"), "\(buddhist)")
		let japanese = DatePreferences.Format.system.text(year: 2026, month: 12, day: 16, withYear: true, calendar: calendar(.japanese))
		#expect(!japanese.contains("2026") && japanese.contains("16"), "Reiwa 8, not Reiwa 2026: \(japanese)")
		let date = calendar(.buddhist).civil.date(from: DateComponents(year: 2026, month: 12, day: 16)) ?? .now
		#expect(DatePreferences.Format.yearMonthDay.text(date, withYear: true, calendar: calendar(.japanese)) == "2026-12-16", "the parts are read in the civil calendar")
	}

	@Test func theWeekStartsWhereTheSettingSays() {
		#expect(DatePreferences.WeekStart.monday.firstWeekday(system: 1) == 2)
		#expect(DatePreferences.WeekStart.saturday.firstWeekday(system: 1) == 7)
		#expect(DatePreferences.WeekStart.system.firstWeekday(system: 2) == 2)
	}

	@Test func aJulyFiscalYearRunsJulyToJuneAndIsNamedForItsEnd() {
		let march = Month(year: 2026, month: 3)
		let year = DatePreferences.fiscalYear(containing: march, startMonth: 7)
		#expect(year == ReportPeriod(first: Month(year: 2025, month: 7), last: Month(year: 2026, month: 6)))
		#expect(SankeySpan.year.period(containing: march, current: year, fiscalStart: 7) == year)
		#expect(SankeySpan.year.title(of: year, fiscalStart: 7) == "FY 2026")
		#expect(MonthSpan.year.period(endingIn: march, current: year, fiscalStart: 7) == year)
	}

	@Test func aPastYearStartsAtTheLastOneThatsOver() {
		let december = Month(year: 2026, month: 12)
		#expect(DatePreferences.lastFullYear(in: december, startMonth: 1) == 2025)
		#expect(DatePreferences.lastFullYear(in: december, startMonth: 7) == 2026, "July 2025 to June 2026 is over")
		#expect(DatePreferences.lastFullYear(in: Month(year: 2026, month: 6), startMonth: 7) == 2025, "June is still in its year")
		#expect(DatePreferences.yearName(2026, startMonth: 7) == "FY 2026")
		#expect(DatePreferences.yearName(2026, startMonth: 1) == "2026")
	}

	@Test func fiscalQuartersCountFromTheFiscalYearsFirstMonth() {
		let august = Month(year: 2026, month: 8)
		let quarter = SankeySpan.quarter.period(containing: august, current: ReportPeriod(first: august, last: august), fiscalStart: 7)
		#expect(quarter == ReportPeriod(first: Month(year: 2026, month: 7), last: Month(year: 2026, month: 9)))
		#expect(SankeySpan.quarter.title(of: quarter, fiscalStart: 7) == "Q1 FY 2027")
	}

	@Test func aJanuaryStartIsTheCalendarYearWithItsOldNames() {
		let may = Month(year: 2026, month: 5)
		let quarter = SankeySpan.quarter.period(containing: may, current: ReportPeriod(first: may, last: may), fiscalStart: 1)
		#expect(quarter == ReportPeriod(first: Month(year: 2026, month: 4), last: Month(year: 2026, month: 6)))
		#expect(SankeySpan.quarter.title(of: quarter, fiscalStart: 1) == "Q2 2026")
		let year = SankeySpan.year.period(containing: may, current: quarter, fiscalStart: 1)
		#expect(year == ReportPeriod(first: Month(year: 2026, month: 1), last: Month(year: 2026, month: 12)))
		#expect(SankeySpan.year.title(of: year, fiscalStart: 1) == "2026")
	}

	// MARK: Experience

	@Test func eachExperienceLevelShowsItsOwnAmountOfHelp() {
		#expect(ExperienceLevel.new.showsExplainers && ExperienceLevel.new.showsWhatsThis)
		#expect(!ExperienceLevel.some.showsExplainers && ExperienceLevel.some.showsWhatsThis)
		#expect(!ExperienceLevel.experienced.showsExplainers && !ExperienceLevel.experienced.showsWhatsThis)
		#expect(ExperienceLevel.stored(in: freshDefaults()) == .some, "skipping onboarding lands in the middle")
	}

	@Test func theOnboardingAnswerBecomesTheExperienceLevel() {
		let defaults = freshDefaults()
		let saved = AppPreferences.store
		AppPreferences.store = defaults
		defer { AppPreferences.store = saved }
		let hints = FirstTimeHints(defaults: defaults)
		hints.experienceLevel = ExperienceLevel(OnboardingFlow.Experience.experienced)
		#expect(ExperienceLevel.stored(in: defaults) == .experienced)
	}

	// MARK: Nudges

	@Test func billRemindersAreOnForThreeDaysUntilChanged() {
		let defaults = freshDefaults()
		#expect(NudgePreferences.remindsAboutBills(defaults: defaults))
		#expect(NudgePreferences.billReminderDays(defaults: defaults) == 3)
		defaults.set(false, forKey: NudgePreferences.billRemindersKey)
		defaults.set(7, forKey: NudgePreferences.billReminderDaysKey)
		#expect(!NudgePreferences.remindsAboutBills(defaults: defaults))
		#expect(NudgePreferences.billReminderDays(defaults: defaults) == 7)
	}

	@Test func packetNotesKeyByTheEndYearOfTheFiscalYearHoldingTheLastDay() {
		// docs/finance/statements.md ST-3.2, the July-start examples.
		#expect(DatePreferences.statementYear(of: "2026-12-15", startMonth: 7) == 2027)
		#expect(DatePreferences.statementYear(of: "2027-03-15", startMonth: 7) == 2027)
		#expect(DatePreferences.statementYear(of: "2027-06-30", startMonth: 7) == 2027)
		#expect(DatePreferences.statementYear(of: "2026-09-30", startMonth: 7) == 2027, "Q1 FY 2027 shares the whole year's key")
		#expect(DatePreferences.statementYear(of: "2026-06-30", startMonth: 7) == 2026)
		#expect(DatePreferences.statementYear(of: "2026-12-31", startMonth: 1) == 2026)
	}
}
