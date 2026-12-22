import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// The seasonal layers' dates (design/system.md §9): real dates in the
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

	@Test func snowFallsAllOfDecemberAndNoOtherMonth() {
		#expect(layers("2026-11-30T23:59") == [])
		#expect(layers("2026-12-01T00:00").contains(.snow))
		#expect(layers("2026-12-31T12:00").contains(.snow))
		#expect(!layers("2027-01-01T12:00").contains(.snow))
	}

	@Test func theNewYearRunsFromSixOnNewYearsEveToTheEndOfNewYearsDay() {
		#expect(!layers("2026-12-31T17:59").contains(.newYear))
		#expect(layers("2026-12-31T18:00").contains(.newYear))
		#expect(layers("2027-01-01T23:59").contains(.newYear))
		#expect(!layers("2027-01-02T00:00").contains(.newYear))
	}

	@Test func leavesFallMondayToSundayOfUSThanksgivingWeek() {
		#expect(SeasonalCalendar.thanksgiving(year: 2026, calendar: calendar("America/New_York")) == 26)
		#expect(SeasonalCalendar.thanksgiving(year: 2027, calendar: calendar("America/New_York")) == 25)
		#expect(!layers("2026-11-22T12:00").contains(.autumnLeaves))
		#expect(layers("2026-11-23T00:00").contains(.autumnLeaves))
		#expect(layers("2026-11-29T23:59").contains(.autumnLeaves))
		#expect(!layers("2026-11-30T00:00").contains(.autumnLeaves))
	}

	@Test func halloweenIsOneDay() {
		#expect(!layers("2026-10-30T23:59").contains(.halloween))
		#expect(layers("2026-10-31T00:00") == [.halloween])
		#expect(!layers("2026-11-01T00:00").contains(.halloween))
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
		let eve = at("2026-12-31T20:00", "UTC")
		#expect(SeasonalCalendar.layers(at: eve, calendar: calendar("Europe/London"), budgetAge: nil).contains(.newYear))
		#expect(!SeasonalCalendar.layers(at: eve, calendar: calendar("America/Los_Angeles"), budgetAge: nil).contains(.newYear))
	}

	@Test func snowStartsOffInTheSouthernHemisphereAndASwitchWins() {
		let defaults = InMemoryDefaults()
		#expect(!SeasonalSettings.isOn(.snow, in: defaults, region: "AU"))
		#expect(!SeasonalSettings.isOn(.snow, in: defaults, region: "ar"))
		#expect(SeasonalSettings.isOn(.snow, in: defaults, region: "US"))
		#expect(SeasonalSettings.isOn(.halloween, in: defaults, region: "AU"))
		defaults.set(true, forKey: SeasonalLayer.snow.storageKey)
		#expect(SeasonalSettings.isOn(.snow, in: defaults, region: "AU"))
	}

	@Test func theMasterSwitchTurnsEveryLayerOff() {
		let defaults = InMemoryDefaults()
		defaults.set(false, forKey: SeasonalSettings.enabledKey)
		let state = SeasonalState.resolve(now: at("2026-12-31T20:00"), calendar: calendar("America/New_York"), budgetAge: 1, defaults: defaults, argument: nil, region: "US")
		#expect(state.layers.isEmpty)
		#expect(state.budgetAge == nil && state.newYear == nil)
	}

	@Test func oneLayerSwitchedOffLeavesTheOthers() {
		let defaults = InMemoryDefaults()
		defaults.set(false, forKey: SeasonalLayer.snow.storageKey)
		let state = SeasonalState.resolve(now: at("2026-12-31T20:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: defaults, argument: nil, region: "US")
		#expect(state.layers == [.newYear])
	}

	@Test(arguments: [
		(PretendDay.december, SeasonalLayer.snow),
		(.newYearsEve, .newYear),
		(.newYearsDay, .newYear),
		(.thanksgivingWeek, .autumnLeaves),
		(.halloween, .halloween),
		(.budgetBirthday, .budgetBirthday)
	])
	func pretendShowsItsLayerOnAnyDay(pretend: PretendDay, layer: SeasonalLayer) {
		let defaults = InMemoryDefaults()
		defaults.set(pretend.rawValue, forKey: PretendDay.storageKey)
		let state = SeasonalState.resolve(now: at("2026-07-04T12:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: defaults, argument: nil, region: "US")
		#expect(state.layers.contains(layer))
	}

	@Test func aPretendBirthdaySaysOneYearOld() {
		let defaults = InMemoryDefaults()
		defaults.set(PretendDay.budgetBirthday.rawValue, forKey: PretendDay.storageKey)
		let state = SeasonalState.resolve(now: at("2026-07-04T12:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: defaults, argument: nil, region: "US")
		#expect(state.budgetAge == 1)
		#expect(SeasonalWords.birthday(1) == "One year old today")
		#expect(SeasonalWords.birthday(3) == "3 years old today")
	}

	@Test func theLaunchArgumentWinsOverTheSetting() {
		let defaults = InMemoryDefaults()
		defaults.set(PretendDay.halloween.rawValue, forKey: PretendDay.storageKey)
		let state = SeasonalState.resolve(now: at("2026-07-04T12:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: defaults, argument: "2026-12-24", region: "US")
		#expect(state.layers == [.snow])
	}

	/// "Pretend it's" and -VeritasPretendDate move the layers' clock only.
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

	@Test func theNewYearIsOneEventFromDecember31sEveningThroughJanuary1() {
		let defaults = InMemoryDefaults()
		let newYork = calendar("America/New_York")
		func state(_ time: String) -> SeasonalState {
			SeasonalState.resolve(now: at(time), calendar: newYork, budgetAge: nil, defaults: defaults, argument: nil, region: "US")
		}
		let eve = state("2026-12-31T20:00")
		let day = state("2027-01-01T09:00")
		#expect(eve.marker(for: .newYear) == "2027")
		#expect(day.marker(for: .newYear) == "2027")
		#expect(eve.day == "2026-12-31")
		#expect(day.marker(for: .autumnLeaves) == nil, "a layer that's off records nothing")
		#expect(state("2026-11-24T09:00").marker(for: .autumnLeaves) == "2026-11-24")

		defaults.set(PretendDay.newYearsEve.rawValue, forKey: PretendDay.storageKey)
		#expect(state("2026-12-21T09:00").marker(for: .newYear) == "pretend 2027", "previewing never uses up the real New Year")
	}

	@Test func theJanuaryThatIsStartingIsTheOneThatSparkles() {
		let eve = SeasonalState.resolve(now: at("2026-12-31T20:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: InMemoryDefaults(), argument: nil, region: "US")
		#expect(eve.newYear == 2027)
		#expect(eve.sparkles(year: 2027, month: 1))
		#expect(!eve.sparkles(year: 2026, month: 1))
		#expect(!eve.sparkles(year: 2027, month: 2))
		let day = SeasonalState.resolve(now: at("2027-01-01T10:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: InMemoryDefaults(), argument: nil, region: "US")
		#expect(day.sparkles(year: 2027, month: 1))
		let december = SeasonalState.resolve(now: at("2026-12-10T10:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: InMemoryDefaults(), argument: nil, region: "US")
		#expect(december.newYear == nil, "snow alone never sparkles")
		let off = InMemoryDefaults()
		off.set(false, forKey: SeasonalLayer.newYear.storageKey)
		#expect(SeasonalState.resolve(now: at("2026-12-31T20:00"), calendar: calendar("America/New_York"), budgetAge: nil, defaults: off, argument: nil, region: "US").newYear == nil)
	}

	/// CEL-3 (docs/finance/celebrations.md): only the change from active into
	/// reached, and only right after the person's own edit.
	@Test func aGoalCelebratesOnlyOnTheChangeIntoReached() {
		#expect(Celebrations.goalReached(from: .active, to: .reached))
		for (old, new) in [(GoalState.reached, GoalState.reached), (.closed, .reached), (.active, .reachedSpent), (.reachedSpent, .reached), (.reached, .active)] {
			#expect(!Celebrations.goalReached(from: old, to: new), "\(old) to \(new)")
		}
	}

	@Test func theRingTheCheckAndTheBurstPlayOnlyTogetherAfterYourOwnEdit() {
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
