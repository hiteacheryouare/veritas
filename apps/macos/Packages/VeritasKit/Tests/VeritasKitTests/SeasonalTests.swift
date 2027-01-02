import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The seasonal touches' dates (design/system.md §9): real dates in the
/// person's time zone, and a pretend date that never reaches the budget.
struct SeasonalTests {
	private func calendar(_ zone: String) -> Calendar {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(identifier: zone)!
		return calendar
	}

	private func at(_ text: String, _ zone: String = "America/New_York") -> Date {
		let parts = text.split(whereSeparator: { "-T:".contains($0) }).map { Int($0)! }
		return calendar(zone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4]))!
	}

	private func layers(_ text: String, _ zone: String = "America/New_York", age: UInt32? = nil) -> Set<SeasonalLayer> {
		SeasonalCalendar.layers(at: at(text, zone), calendar: calendar(zone), budgetAge: age)
	}

	private func state(_ text: String, region: String? = "US", age: UInt32? = nil, defaults: InMemoryDefaults = InMemoryDefaults()) -> SeasonalState {
		SeasonalState.resolve(now: at(text), calendar: calendar("America/New_York"), budgetAge: age, defaults: defaults, argument: nil, region: region)
	}

	private func turningOn(_ layers: SeasonalLayer...) -> InMemoryDefaults {
		let defaults = InMemoryDefaults()
		for layer in layers { defaults.set(true, forKey: layer.storageKey) }
		return defaults
	}

	@Test func decembersFrostAndRibbonLastAllMonth() {
		#expect(!layers("2026-11-30T23:59").contains(.snow))
		for day in ["2026-12-01T00:00", "2026-12-31T23:59"] { #expect(layers(day).isSuperset(of: [.snow, .wrappedRibbon])) }
		#expect(layers("2027-01-01T00:00").isDisjoint(with: [.snow, .wrappedRibbon]))
	}

	@Test func leavesFallAllOfOctoberAndNovember() {
		#expect(!layers("2026-09-30T23:59").contains(.autumnLeaves))
		for day in ["2026-10-01T00:00", "2026-10-31T12:00", "2026-11-30T23:59"] { #expect(layers(day).contains(.autumnLeaves)) }
		#expect(!layers("2026-12-01T00:00").contains(.autumnLeaves))
		#expect(state("2026-10-15T12:00", region: "AU").layers.contains(.autumnLeaves), "everywhere")
	}

	@Test func halloweenAndIndependenceDayAreOneDay() {
		#expect(!layers("2026-10-30T23:59").contains(.halloween))
		#expect(layers("2026-10-31T00:00") == [.halloween, .autumnLeaves, .monthEnd])
		#expect(!layers("2026-11-01T00:00").contains(.halloween))
		#expect(layers("2026-07-04T12:00") == [.independenceDay])
		#expect(layers("2026-07-03T23:59").isEmpty && layers("2026-07-05T00:00").isEmpty)
	}

	@Test func theNewYearIsJanuaryAndTheCoinIsDatedForTenDays() {
		#expect(!layers("2026-12-31T23:59").contains(.newYear))
		#expect(state("2027-01-01T00:00").coin?.side == .year(2027))
		#expect(state("2027-01-10T23:59").coin?.side == .year(2027))
		let later = state("2027-01-11T00:00")
		#expect(later.coin == nil)
		#expect(later.rollsYear(Month(year: 2027, month: 1)), "the year still rolls the first time January opens")
		#expect(!later.rollsYear(Month(year: 2026, month: 1)) && !later.rollsYear(Month(year: 2027, month: 2)))
		#expect(!state("2027-02-01T12:00").rollsYear(Month(year: 2027, month: 1)))
	}

	@Test func theLastDayOfAnyMonthTurnsItsCorner() {
		for day in ["2027-02-28", "2028-02-29", "2026-04-30", "2026-12-31"] { #expect(layers("\(day)T12:00").contains(.monthEnd), "\(day)") }
		#expect(!layers("2028-02-28T12:00").contains(.monthEnd))
		let state = state("2026-04-30T12:00")
		#expect(state.turnsCorner(Month(year: 2026, month: 4)) && !state.turnsCorner(Month(year: 2026, month: 5)))
	}

	/// The days the US Naval Observatory lists, read in New York.
	@Test(arguments: [
		("2026-03-20", Season.spring), ("2026-06-21", .summer), ("2026-09-22", .autumn), ("2026-12-21", .winter),
		("2027-03-20", .spring), ("2027-06-21", .summer), ("2027-09-23", .autumn), ("2027-12-21", .winter)
	])
	func aSeasonStartsOnItsEquinoxOrSolstice(day: String, season: Season) {
		let state = state("\(day)T12:00")
		#expect(state.season == season)
		#expect(state.coin?.side == (season == .winter ? .snowflake : .season(season)))
		#expect(self.state("\(day)T12:00", region: "NZ").season == season.opposite, "swapped south of the equator")
		let new = calendar("America/New_York")
		for shift in [-1, 1] {
			let other = new.date(byAdding: .day, value: shift, to: at("\(day)T12:00"))!
			#expect(SeasonalCalendar.season(startingOn: other, calendar: new, isSouthern: false) == nil)
		}
	}

	@Test func aSeasonStartsOnTheDayItIsWhereYouAre() {
		// September 23, 2026 at 00:05 UTC.
		let moment = at("2026-09-23T00:30", "UTC")
		#expect(SeasonalCalendar.season(startingOn: moment, calendar: calendar("Europe/London"), isSouthern: false) == .autumn)
		#expect(SeasonalCalendar.season(startingOn: moment, calendar: calendar("America/New_York"), isSouthern: false) == .autumn, "still the 22nd there")
		#expect(SeasonalCalendar.season(startingOn: at("2026-09-22T12:00", "Europe/London"), calendar: calendar("Europe/London"), isSouthern: false) == nil)
	}

	@Test func theHolidaysFallWhereTheirCalendarsPutThem() {
		#expect(layers("2026-12-25T12:00").contains(.christmas) && !layers("2026-12-24T12:00").contains(.christmas))
		// Hanukkah 2026 begins the evening of December 4 and ends December 12.
		#expect(!layers("2026-12-04T16:59").contains(.hanukkah) && layers("2026-12-04T17:00").contains(.hanukkah))
		#expect(layers("2026-12-05T09:00").contains(.hanukkah) && layers("2026-12-12T12:00").contains(.hanukkah))
		#expect(!layers("2026-12-13T12:00").contains(.hanukkah))
		// Eid al-Fitr and Eid al-Adha 2026.
		#expect(layers("2026-03-20T12:00").contains(.eid) && layers("2026-05-27T12:00").contains(.eid))
		#expect(!layers("2026-03-19T12:00").contains(.eid) && !layers("2026-03-21T12:00").contains(.eid))
	}

	@Test func theBirthdayIsWhateverTheCoreSays() {
		#expect(layers("2026-06-12T12:00", age: 1) == [.budgetBirthday])
		#expect(layers("2026-06-12T12:00", age: nil) == [])
		#expect(layers("2026-06-12T12:00", age: 0) == [])
	}

	@Test func theSameMomentReadsInThePersonsOwnTimeZone() {
		let moment = at("2026-12-01T03:00", "UTC")
		#expect(!SeasonalCalendar.layers(at: moment, calendar: calendar("America/New_York"), budgetAge: nil).contains(.snow))
		#expect(SeasonalCalendar.layers(at: moment, calendar: calendar("Europe/London"), budgetAge: nil).contains(.snow))
	}

	@Test func whatIsOnFromTheStart() {
		let defaults = InMemoryDefaults()
		func isOn(_ layer: SeasonalLayer, _ region: String?) -> Bool { SeasonalSettings.isOn(layer, in: defaults, region: region) }
		for layer in [SeasonalLayer.christmas, .hanukkah, .eid] { #expect(!isOn(layer, "US") && !isOn(layer, "SA"), "\(layer)") }
		#expect(isOn(.independenceDay, "US") && isOn(.independenceDay, "us"))
		for region in ["CA", "GB", nil] { #expect(!isOn(.independenceDay, region)) }
		#expect(isOn(.snow, "US") && !isOn(.snow, "AU") && !isOn(.snow, "ar"))
		for layer in [SeasonalLayer.newYear, .autumnLeaves, .halloween, .wrappedRibbon, .seasonStart, .monthEnd, .budgetBirthday] { #expect(isOn(layer, "AU"), "\(layer)") }
		defaults.set(true, forKey: SeasonalLayer.snow.storageKey)
		defaults.set(true, forKey: SeasonalLayer.independenceDay.storageKey)
		#expect(isOn(.snow, "AU") && isOn(.independenceDay, "GB"), "a switch wins over the region")
	}

	/// Settings people already have keep working.
	@Test func theStoredNamesStay() {
		#expect(SeasonalSettings.enabledKey == "seasonal.enabled")
		#expect(SeasonalLayer.allCases.prefix(4).map(\.storageKey) == ["seasonal.newYear", "seasonal.autumnLeaves", "seasonal.halloween", "seasonal.snow"])
		#expect(SeasonalLayer.budgetBirthday.storageKey == "seasonal.budgetBirthday")
		#expect(ToBudgetCelebration.storageKey == "celebrateToBudgetZero" && Celebrations.goalReachedKey == "celebrate.goalReached")
	}

	@Test func theMasterSwitchTurnsEverythingOff() {
		let defaults = turningOn(.christmas)
		defaults.set(false, forKey: SeasonalSettings.enabledKey)
		#expect(state("2026-12-25T12:00", age: 1, defaults: defaults).layers.isEmpty)
		#expect(state("2026-12-25T12:00", age: 1, defaults: defaults).budgetAge == nil)
	}

	@Test func oneSwitchedOffLeavesTheOthers() {
		let defaults = InMemoryDefaults()
		defaults.set(false, forKey: SeasonalLayer.snow.storageKey)
		#expect(state("2026-12-31T20:00", defaults: defaults).layers == [.wrappedRibbon, .monthEnd])
	}

	@Test func theCoinShowsOneThingAtATime() {
		#expect(state("2026-10-31T12:00").coin?.side == .pumpkin)
		#expect(state("2026-12-15T12:00").coin?.side == .snowflake)
		#expect(state("2026-12-25T12:00").coin?.side == .snowflake, "Christmas starts off")
		#expect(state("2026-12-25T12:00", defaults: turningOn(.christmas)).coin?.side == .tree)
		#expect(state("2026-12-08T12:00", defaults: turningOn(.hanukkah)).coin?.side == .dreidel, "over December's snowflake")
		#expect(state("2026-12-25T12:00", defaults: turningOn(.christmas, .hanukkah)).coin?.side == .tree)
		#expect(state("2026-03-20T12:00", defaults: turningOn(.eid)).coin?.side == .crescent, "over the first day of spring")
		#expect(state("2026-07-04T12:00").coin?.side == .firework)
		#expect(state("2026-07-04T12:00", region: "GB").coin == nil)
		#expect(state("2026-08-12T12:00").coin == nil)
	}

	@Test func theRibbonNeedsThisYearsWrapped() {
		var december = state("2026-12-10T12:00")
		#expect(december.wrappedYear == nil)
		december.openWrapped(in: [2024, 2025])
		#expect(december.wrappedYear == nil)
		december.openWrapped(in: [2025, 2026])
		#expect(december.wrappedYear == 2026)
		var january = state("2027-01-02T12:00")
		january.openWrapped(in: [2026, 2027])
		#expect(january.wrappedYear == nil)
	}

	@Test(arguments: PretendDay.allCases.filter { $0 != .real })
	func pretendShowsItsTouchOnAnyDay(pretend: PretendDay) throws {
		let layer = try #require(pretend.layer)
		for region in ["US", "AU"] {
			let defaults = turningOn(layer)
			defaults.set(pretend.rawValue, forKey: PretendDay.storageKey)
			let state = state("2026-08-12T12:00", region: region, defaults: defaults)
			#expect(state.layers.contains(layer) && state.isPretend)
			if let season = pretend.season { #expect(state.season == season, "\(region): the season asked for, in this hemisphere") }
		}
	}

	@Test func aPretendBirthdaySaysOneYearOld() {
		let defaults = InMemoryDefaults()
		defaults.set(PretendDay.budgetBirthday.rawValue, forKey: PretendDay.storageKey)
		#expect(state("2026-08-12T12:00", defaults: defaults).budgetAge == 1)
		#expect(SeasonalWords.birthday(1) == "One year old today")
		#expect(SeasonalWords.birthday(3) == "3 years old today")
	}

	@Test func theLaunchArgumentWinsOverTheSetting() {
		let defaults = InMemoryDefaults()
		defaults.set(PretendDay.halloween.rawValue, forKey: PretendDay.storageKey)
		let state = SeasonalState.resolve(now: at("2026-07-04T12:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: defaults, argument: "2026-12-24", region: "US")
		#expect(state.layers == [.snow, .wrappedRibbon])
	}

	/// "Pretend it's" and -VeritasPretendDate move the touches' clock only.
	@Test func pretendingNeverMovesTheBudgetsToday() {
		let defaults = InMemoryDefaults()
		defaults.set(PretendDay.newYearsDay.rawValue, forKey: PretendDay.storageKey)
		AppClock.$override.withValue(AppClock(day: "2026-07-04")) {
			let state = SeasonalState.resolve(budgetAge: nil, defaults: defaults, argument: "2026-12-24", region: "US")
			#expect(state.layers.contains(.snow))
			#expect(WorkspaceModel.today() == "2026-07-04")
			#expect(CivilDate.month(AppClock.shared.now) == CivilDate.month(CivilDate.date("2026-07-04")!))
		}
	}

	@Test func aTouchPlaysOncePerEventAndPreviewsNeverUseItUp() throws {
		#expect(state("2026-12-01T09:00").marker(for: .snow) == state("2026-12-31T09:00").marker(for: .snow), "the frost grows once a December")
		#expect(state("2027-12-01T09:00").marker(for: .snow) != state("2026-12-31T09:00").marker(for: .snow))
		#expect(state("2027-01-01T09:00").marker(for: .newYear) == state("2027-01-20T09:00").marker(for: .newYear))
		#expect(state("2026-10-31T09:00").marker(for: .halloween) == "2026-10-31")
		#expect(state("2026-08-12T09:00").marker(for: .halloween) == nil, "nothing to record while it's off")

		let plays = SeasonalPlays(InMemoryDefaults())
		plays.record("frost", marker: "2026", isPreview: true)
		#expect(plays.isDue("frost", marker: "2026", isPreview: false))
		#expect(!plays.isDue("frost", marker: "2026", isPreview: true))
		plays.record("frost", marker: "2026", isPreview: false)
		plays.forgetPreviews()
		#expect(plays.isDue("frost", marker: "2026", isPreview: true), "a new pretend day plays again")
		#expect(!plays.isDue("frost", marker: "2026", isPreview: false))
		#expect(plays.isDue("frost", marker: "2027", isPreview: false))
	}

	/// CEL-3 (docs/finance/celebrations.md): only the change from active into
	/// reached, and only right after the person's own edit.
	@Test func aGoalCelebratesOnlyOnTheChangeIntoReached() {
		#expect(Celebrations.goalReached(from: .active, to: .reached))
		for (old, new) in [(GoalState.reached, GoalState.reached), (.closed, .reached), (.active, .reachedSpent), (.reachedSpent, .reached), (.reached, .active)] {
			#expect(!Celebrations.goalReached(from: old, to: new), "\(old) to \(new)")
		}
	}

	@Test func theRingTurnsOverOnlyAfterYourOwnEdit() {
		#expect(Celebrations.goalReachedPlays(from: .active, to: .reached, isOn: true, reduceMotion: false, isOwnEdit: true))
		let plain: [(Bool, Bool, Bool, String)] = [
			(true, false, false, "undo, redo, sync or the daily run"),
			(false, false, true, "the setting off"),
			(true, true, true, "Reduce Motion"),
		]
		for (isOn, reduceMotion, ownEdit, why) in plain {
			#expect(!Celebrations.goalReachedPlays(from: .active, to: .reached, isOn: isOn, reduceMotion: reduceMotion, isOwnEdit: ownEdit), "\(why)")
		}
		var asked = false
		_ = Celebrations.goalReachedPlays(from: .reached, to: .reached, isOn: true, reduceMotion: false, isOwnEdit: { asked = true; return true }())
		#expect(!asked, "a render with no change into reached never asks about the edit")
	}

	@Test func onlyTheEditsThatCanReachAGoalCount() {
		let month = Month(year: 2026, month: 12)
		#expect(Celebrations.mayReachGoal(after: .setBudget(month: month, categoryId: "c", amount: 1)))
		#expect(Celebrations.mayReachGoal(after: .moveBudget(month: month, amount: 1, fromCategoryId: nil, toCategoryId: "c")))
		#expect(!Celebrations.mayReachGoal(after: .deleteTransaction(transactionId: "t")))
		#expect(!Celebrations.mayReachGoal(after: .reopenGoal(goalId: "g")))
		#expect(!Celebrations.mayReachGoal(after: .retargetGoal(goalId: "g", target: 1, targetDate: nil)))
	}
}
