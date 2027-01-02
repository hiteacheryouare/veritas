import Testing
import VeritasCore
@testable import VeritasKit

/// The Bills page's words (BL-6 rule 8) from the core's figures and cards.
struct BillsPageWordsTests {
	let format = MoneyFormat()
	let today = "2026-12-24"

	func card(
		date: String, status: BillStatus = .upcoming, missed: UInt32 = 0, dueToday: Bool = false,
		later: [String] = [], flow: BillFlow = .out, postsAmount: Int64? = -1_000
	) -> BillCard {
		BillCard(
			billId: "rent", name: "Rent", payeeName: nil, icon: nil, accountName: nil, categoryName: nil, flow: flow, filing: flow == .in ? .paycheck : .bill, allowedFilings: [.bill, .scheduled], inLeftToPay: flow == .out,
			amount: BillFigure(low: 1_000, high: 1_000, about: false, noAmountCount: 0), date: date, status: status,
			missedCount: missed, dueToday: dueToday, laterDates: later, autoPost: false, postsAmount: postsAmount,
			canSkip: true
		)
	}

	func paid(count: UInt32, flow: BillFlow = .out, state: BillState? = .active, next: String? = nil) -> PaidBillCard {
		PaidBillCard(
			billId: "rent", name: "Rent", payeeName: nil, icon: nil, flow: flow, filing: flow == .in ? .paycheck : .bill, amount: 1_000, count: count,
			lastDate: "2026-12-17", state: state, nextDate: next
		)
	}

	@Test func theThreeFiguresNameTheirDayAndMonth() {
		#expect(BillWords.leftToPay(through: "2026-12-31") == "Left to pay by \(BillWords.day("2026-12-31"))")
		#expect(BillWords.comingIn(through: "2026-12-31") == "Still coming in by \(BillWords.day("2026-12-31"))")
		#expect(BillWords.paidIn(month: "2026-12") == "Paid in December")
		let words = [BillWords.leftToPay(through: "2026-12-31"), BillWords.paidIn(month: "2026-12"), BillWords.comingIn(through: "2026-12-31")]
		#expect(!words.contains { $0.localizedCaseInsensitiveContains("spending") }, "BL-6 rule 8")
	}

	@Test func aFigureIsOneAmountARangeOrOnlyBillsWithNoAmount() {
		let exact = BillWords.figure(BillFigure(low: 165_000, high: 165_000, about: false, noAmountCount: 0), format: format)
		#expect(exact.qualifier == nil)
		#expect(exact.figures == format.amount(165_000))
		#expect(exact.note == nil)

		let range = BillWords.figure(BillFigure(low: 240_000, high: 260_000, about: true, noAmountCount: 0), format: format)
		#expect(range.qualifier == "about")
		#expect(range.figures == "\(format.amount(240_000)) to \(format.amount(260_000))", "a range is never shown as its middle")
		let ends = BillWords.rangeEnds(BillFigure(low: 240_000, high: 260_000, about: true, noAmountCount: 0), format: format)
		#expect(ends?.low == "\(format.amount(240_000)) to")
		#expect(ends?.high == format.amount(260_000))
		#expect(BillWords.rangeEnds(BillFigure(low: 165_000, high: 165_000, about: false, noAmountCount: 0), format: format) == nil)

		#expect(BillFigure(stated: .between(low: -240_000, high: -260_000)) == BillFigure(low: 240_000, high: 260_000, about: false, noAmountCount: 0), "a paused bill's range reads low to high")
		#expect(BillFigure(stated: .about(amount: -9_000)) == BillFigure(low: 9_000, high: 9_000, about: true, noAmountCount: 0))
		#expect(BillWords.amountSpoken(.about(amount: 240_000), isIncome: true, format: format) == "income about \(format.amount(240_000))")

		let mixed = BillWords.figure(BillFigure(low: 4_500, high: 4_500, about: false, noAmountCount: 2), format: format)
		#expect(mixed.figures == format.amount(4_500))
		#expect(mixed.note == "plus 2 with no amount", "bills, paychecks and scheduled transactions alike")

		let none = BillWords.figure(BillFigure(low: 0, high: 0, about: true, noAmountCount: 1), format: format)
		#expect(none.figures == nil, "no amount isn't shown as zero")
		#expect(none.qualifier == nil, "nothing to be about")
		#expect(none.note == "1 with no amount")
		#expect(BillWords.spoken(BillFigure(low: 0, high: 0, about: true, noAmountCount: 1), format: format) == "1 with no amount")

		let nothing = BillWords.figure(BillFigure(low: 0, high: 0, about: false, noAmountCount: 0), format: format)
		#expect(nothing.figures == format.amount(0), "nothing left to pay reads as zero")
	}

	@Test func theScheduledLineAndTheDayTotalsSayWhatHasNoAmount() {
		let mixed = BillFigure(low: 4_800, high: 4_800, about: false, noAmountCount: 1)
		let line = BillWords.scheduledInLeft(ScheduledPart(figure: mixed, count: 4, missedCount: 0, noAmountDates: 3), format: format)
		#expect(line == "\(format.amount(4_800)) in 4 scheduled transactions, 3 with no amount", "dates, like the 4")
		let none = BillFigure(low: 0, high: 0, about: false, noAmountCount: 1), nothing = BillFigure(low: 0, high: 0, about: false, noAmountCount: 0)
		#expect(BillWords.scheduledInLeft(ScheduledPart(figure: none, count: 1, missedCount: 0, noAmountDates: 1), format: format) == "1 scheduled transaction with no amount")

		func totals(_ toPay: BillFigure) -> [String] {
			BillWords.dayTotals(CalendarDay(date: today, entries: [], toPay: toPay, paid: 0, comingIn: nothing, received: 0), format: format).map(\.figure)
		}
		#expect(totals(mixed) == ["\(format.amount(4_800)) plus 1 with no amount"])
		#expect(totals(none) == ["1 with no amount"])
		#expect(totals(nothing).isEmpty)
	}

	@Test func aPaycheckIsNeverOfferedAutoPostAndOneThatHasItIsntMarkedReceived() {
		func notice(_ filing: BillFiling, autoPost: Bool, _ problem: BillAccountProblem? = nil) -> String {
			BillWords.countedTwice(BillSummary(
				id: "pay", name: "Pay", payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil, scheduledAmount: 1_000, isIncome: true, flow: .in,
				autoPost: autoPost, accountProblem: problem, nextDate: nil, state: .active, status: .scheduled, draft: nil, customRule: false, filing: filing, allowedFilings: [filing]
			))
		}
		for filing in [BillFiling.paycheck, .scheduled] {
			let byHand = notice(filing, autoPost: false)
			#expect(byHand.contains("Mark Received") && !byHand.localizedCaseInsensitiveContains("auto-post"), "BL-5 rule 7")
			let adds = notice(filing, autoPost: true)
			#expect(adds.contains("auto-added") && !adds.contains("Mark Received"))
			#expect(byHand.contains("unless we can match it to"))
			#expect(BillWords.howWeMatch(BillSummary(
				id: "pay", name: "Pay", payeeId: nil, payeeName: nil, accountId: nil, accountName: nil, categoryId: nil, scheduledAmount: 1_000, isIncome: true, flow: .in,
				autoPost: false, accountProblem: nil, nextDate: nil, state: .active, status: .scheduled, draft: nil, customRule: false, filing: filing, allowedFilings: [filing]
			))?.contains("within 2 days") == true, "BL-5 rule 13")
			#expect(byHand != adds)

			let unchosen = notice(filing, autoPost: true, .notChosen)
			#expect(unchosen == notice(filing, autoPost: false, .notChosen), "nothing posts either way")
			#expect(unchosen.contains("the forecast leaves it out") && !unchosen.contains("twice"), "a schedule with no account isn't in the forecast")
			#expect(!unchosen.contains("Mark Received"), "the core refuses it")
			for problem in [BillAccountProblem.deleted, .closed] {
				let (stopped, waiting) = (notice(filing, autoPost: true, problem), notice(filing, autoPost: false, problem))
				for text in [stopped, waiting] {
					#expect(text.contains("forecast still expects") && text.contains("twice") && !text.contains("Mark Received"))
				}
				#expect(stopped == waiting, "neither the automatic posting nor the buttons add it while its account is closed or deleted")
				#expect(stopped.contains("can't add") && !stopped.contains("We add"))
			}
			for problem in [BillAccountProblem.otherDeleted, .otherClosed] {
				let stopped = notice(filing, autoPost: true, problem)
				#expect(stopped == notice(filing, autoPost: false, problem))
				#expect(stopped.contains("won't add") && !stopped.contains("We add") && !stopped.contains("Mark Received") && stopped.contains("forecast still expects"))
			}
		}
	}

	@Test func replacingAShutAccountSaysWhatHappensToTheDatesThatPassed() {
		let once = BillDate.once(date: "2026-12-10")
		let monthly = BillDate.repeat(repeat: BillRepeat(start: "2026-10-10", interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never))
		let parties = BillParties(happens: .paySomeone, from: .account(accountId: "checking"), to: .account(accountId: "old"))
		func changed(_ change: (inout BillParties) -> Void) -> BillParties {
			var changed = parties
			change(&changed)
			return changed
		}
		let (newTo, newFrom) = (changed { $0.to = .account(accountId: "new") }, changed { $0.from = .account(accountId: "savings") })
		func notice(_ date: BillDate, _ problem: BillAccountProblem?, flow: BillFlow = .out, status: BillStatus = .missed, _ now: BillParties) -> String? {
			let draft = BillDraft(name: nil, payeeId: "to-old", accountId: "checking", amount: .exact(amount: -30_000), date: date, categoryId: nil, autoPost: true)
			var editing = BillEditing(id: "move", draft: draft, parties: parties)
			editing.parties = now
			return BillWords.replacesShutAccount(BillSummary(
				id: "move", name: nil, payeeId: "to-old", payeeName: nil, accountId: "checking", accountName: nil, categoryId: nil, scheduledAmount: -30_000,
				isIncome: flow == .in, flow: flow, autoPost: true, accountProblem: problem, nextDate: "2026-12-10", state: .active, status: status,
				draft: draft, customRule: false, filing: .scheduled, allowedFilings: [.scheduled]
			), with: editing)
		}
		for problem in [BillAccountProblem.otherClosed, .otherDeleted] {
			#expect(notice(once, problem, newTo)?.contains("\u{201C}You mark it paid\u{201D} and waits, unpaid,") == true)
			#expect(notice(once, problem, flow: .in, newTo)?.contains("\u{201C}You mark it received\u{201D} and waits until") == true)
			#expect(notice(monthly, problem, newTo)?.contains("come off Left to pay") == true)
			#expect(notice(monthly, problem, newTo)?.hasSuffix("moves to the last one, and if that's unpaid, it waits until you mark it paid.") == true)
			#expect(notice(monthly, problem, flow: .in, newTo)?.hasSuffix("if that money hasn't come in, it waits until you mark it received.") == true)
			#expect(notice(monthly, problem, flow: .move, newTo)?.contains("Left to pay") == false, "a move was never in it")
			#expect(notice(monthly, problem, parties) == nil, "nothing replaced yet")
			#expect(notice(monthly, problem, newFrom) == nil, "the shut account is still there")
			#expect(notice(monthly, problem, status: .upcoming, newTo) == nil, "no date has passed")
		}
		for problem in [BillAccountProblem.closed, .deleted] {
			#expect(notice(once, problem, newFrom)?.contains("\u{201C}You mark it paid\u{201D} and waits, unpaid,") == true)
			#expect(notice(once, problem, flow: .in, newFrom)?.contains("\u{201C}You mark it received\u{201D} and waits until") == true)
			#expect(notice(monthly, problem, newFrom)?.contains("come off Left to pay") == true)
			#expect(notice(once, problem, newTo) == nil, "the shut account is still there")
		}
		#expect(notice(monthly, nil, newTo) == nil)
	}

	@Test func thePaidLaneIsNamedForWhatItHolds() {
		let title = { (cards: [PaidBillCard]) in BillWords.paidLane(cards, month: "2026-11") }
		#expect(title([paid(count: 1)]) == BillWords.paidIn(month: "2026-11"))
		#expect(title([paid(count: 1), paid(count: 1, flow: .in)]) == "Paid and received in November")
		#expect(title([paid(count: 1, flow: .in)]) == "Received in November")
	}

	@Test func aCardsAmountReadsWithItsStateWord() {
		let estimate = BillFigure(low: 9_000, high: 9_000, about: true, noAmountCount: 0)
		#expect(BillWords.cardSpoken(estimate, state: "missed", format: format) == "about \(format.amount(9_000)) missed")
		let none = BillFigure(low: 0, high: 0, about: false, noAmountCount: 1)
		#expect(BillWords.cardSpoken(none, state: "missed", format: format) == "Missed, no amount", "never \"1 with no amount missed\"")
		#expect(BillWords.noAmount(nil) == "No amount")
	}

	@Test func theCardsDateLineSaysWhatIsMissedAndWhatIsToday() {
		#expect(BillWords.cardDate(card(date: today, status: .due, dueToday: true), today: today) == BillWords.day(today, today: today), "the word beside the amount already says today")
		#expect(BillWords.cardDate(card(date: "2026-12-22", status: .missed, missed: 1), today: today) == BillWords.day("2026-12-22", today: today))
		#expect(
			BillWords.cardDate(card(date: "2026-12-03", status: .missed, missed: 3, dueToday: true), today: today)
				== "3 missed since \(BillWords.day("2026-12-03", today: today)), plus today's"
		)
		let soon = BillWords.cardDate(card(date: "2026-12-30"), today: today)
		#expect(soon.hasSuffix(BillWords.day("2026-12-30", today: today)) && soon != BillWords.day("2026-12-30", today: today), "a date this week leads with its weekday: \(soon)")
		#expect(BillWords.cardDate(card(date: "2027-01-15"), today: today) == BillWords.day("2027-01-15", today: today), "past a week it's the plain day")
	}

	@Test func laterDatesAreAlsoDueOnACardThatNeedsYouAndThenOtherwise() {
		#expect(BillWords.laterDates(card(date: "2026-12-26"), today: today) == nil)
		let then = BillWords.laterDates(card(date: "2026-12-26", later: ["2026-12-31"]), today: today)
		#expect(then == "Then \(BillWords.day("2026-12-31", today: today))")
		let also = BillWords.laterDates(card(date: today, status: .due, dueToday: true, later: ["2026-12-31"]), today: today)
		#expect(also == "Also due \(BillWords.day("2026-12-31", today: today))")
		let missed = BillWords.laterDates(card(date: "2026-12-17", status: .missed, missed: 1, later: ["2026-12-31"]), today: today)
		#expect(missed?.hasPrefix("Also due") == true)
	}

	@Test func theWordBesideACardsAmountIsTrueOfAllOfIt() {
		#expect(BillWords.cardWord(card(date: "2026-12-17", status: .missed, missed: 1)) == "missed")
		#expect(BillWords.cardWord(card(date: "2026-12-03", status: .missed, missed: 3, dueToday: true)) == "due", "BL-6 example 15: part of it is due today, not missed")
		#expect(BillWords.cardWord(card(date: today, status: .due, dueToday: true)) == "due today")
		#expect(BillWords.cardWord(card(date: today, status: .due, dueToday: true, flow: .in, postsAmount: 250_000)) == "expected today")
		#expect(BillWords.cardWord(card(date: "2026-12-30")) == "due")
		#expect(BillWords.cardWord(card(date: "2026-12-30", flow: .in, postsAmount: 250_000)) == "expected")
		let posts = BillCard(
			billId: "music", name: "Music", payeeName: nil, icon: nil, accountName: nil, categoryName: nil, flow: .out, filing: .bill, allowedFilings: [.bill, .scheduled], inLeftToPay: true,
			amount: BillFigure(low: 1_099, high: 1_099, about: false, noAmountCount: 0), date: "2026-12-30", status: .upcoming,
			missedCount: 0, dueToday: false, laterDates: [], autoPost: true, postsAmount: -1_099, canSkip: true
		)
		#expect(BillWords.cardWord(posts) == "due", "Coming up reads one way; the foot says we add it")
		let paycheck = card(date: today, status: .due, dueToday: true, later: ["2026-12-31"], flow: .in, postsAmount: 250_000)
		#expect(BillWords.laterDates(paycheck, today: today) == "Also expected \(BillWords.day("2026-12-31", today: today))")
	}

	@Test func theDatesAnAmountPaysAreNamed() {
		let (first, second) = (BillWords.day("2026-12-03", today: today), BillWords.day("2026-12-10", today: today))
		#expect(BillWords.pays([], isIncome: false, today: today) == nil)
		#expect(BillWords.pays(["2026-12-03"], isIncome: false, today: today) == "Pays \(first)")
		#expect(BillWords.pays(["2026-12-03", "2026-12-10"], isIncome: true, today: today) == "Covers \(first) and \(second)")
	}

	@Test func aCardPaidInPartSaysHowMuchAndSkipLetsTheRestGo() {
		var part = card(date: "2026-12-30")
		#expect(BillWords.note(part, today: today, format: format) == nil)
		#expect(BillWords.skip(part) == "Skip Once")
		part.partPaid = BillPartPaid(paid: 90_000, amount: BillFigure(low: 150_000, high: 150_000, about: false, noAmountCount: 0))
		#expect(BillWords.note(part, today: today, format: format) == "\(format.amount(90_000)) of \(format.amount(150_000)) paid")
		#expect(BillWords.skip(part) == "Skip the Rest")
		#expect(BillWords.cardWord(part) == "still due")
	}

	@Test func aCardWithMoreThanOneDateSaysWhichOneIsPaidInPart() {
		let first = "2026-12-03"
		let paid = "Paid \(format.amount(90_000)) toward \(BillWords.day(first, today: today))"
		let whole = "\(format.amount(90_000)) of \(format.amount(150_000)) paid"
		let cards = [
			(card(date: first, status: .missed, missed: 2), paid), (card(date: first, status: .missed, missed: 1, dueToday: true), paid),
			(card(date: first, status: .due, missed: 1, later: ["2026-12-31"]), paid), (card(date: first, status: .due, missed: 1), whole), (card(date: today, status: .due, dueToday: true), whole),
			(card(date: first, status: .missed, missed: 2, flow: .in), "Received \(format.amount(90_000)) toward \(BillWords.day(first, today: today))")
		]
		for (var card, words) in cards {
			card.partPaid = BillPartPaid(paid: 90_000, amount: BillFigure(low: 150_000, high: 150_000, about: false, noAmountCount: 0))
			#expect(BillWords.note(card, today: today, format: format) == words)
		}
	}

	@Test func aPrincipalToBudgetCouldNotCoverSaysWhatItGot() {
		func funding(_ name: String, _ budgeted: Int64, of asked: Int64) -> PrincipalFunding { PrincipalFunding(categoryId: name, categoryName: name, asked: asked, budgeted: budgeted) }
		let (car, home) = (funding("Car", 20_000, of: 35_000), funding("Home", 0, of: 12_000))
		#expect(BillWords.markedPaid("Loans", short: [car], format: format) == "Marked Loans paid and budgeted \(format.amount(20_000)) of \(format.amount(35_000)), all To Budget had")
		#expect(BillWords.markedPaid("Loans", short: [home], format: format) == "Marked Loans paid. To Budget had nothing left for Home.")
		#expect(BillWords.markedPaid("Loans", short: [car, home], format: format) == "Marked Loans paid and budgeted all To Budget had: \(format.amount(20_000)) of \(format.amount(35_000)) in Car and none of \(format.amount(12_000)) in Home")
	}

	@Test func thePrincipalToBudgetIsNamedByItsAmountWhenThereIsOne() {
		func words(_ principal: (String, Int64?)...) -> String {
			BillWords.budget(principal.map { PrincipalToBudget(envelope: $0.0, amount: $0.1) }, format: format)
		}
		#expect(words(("Car loan payment", 35_000)) == "Budget \(format.amount(35_000)) in Car loan payment")
		#expect(words(("Car loan payment", nil)) == "Budget the principal in Car loan payment")
		#expect(words(("Car loan payment", nil), ("Mortgage", nil)) == "Budget each loan's principal in Car loan payment and Mortgage")
		#expect(words(("Car loan payment", nil), ("Mortgage", nil), ("Student loan", nil)) == "Budget each loan's principal in Car loan payment, Mortgage and Student loan")
		#expect(words(("Car loan payment", nil), ("Mortgage", 19_000), ("Student loan", nil)) == "Budget the principal in Car loan payment, \(format.amount(19_000)) in Mortgage and the principal in Student loan")
		#expect(words(("Mortgage", 20_000), ("Car loan payment", nil)) == "Budget \(format.amount(20_000)) in Mortgage and the principal in Car loan payment")
	}

	@Test func theButtonsSayHowManyLoansTheyAnswerFor() {
		#expect([2, 3, 4].map(InterestWords.keepAsTyped) == ["Keep Both as Typed", "Keep All as Typed", "Keep All as Typed"])
		#expect([2, 3, 4].map(InterestWords.useNewInterest) == ["Use New Interest for Both", "Use New Interest for All", "Use New Interest for All"])
	}

	@Test func aPaidCardCountsPaymentsOrDepositsAndSaysWhatBecameOfTheBill() {
		let last = BillWords.day("2026-12-17", today: today)
		#expect(BillWords.paidDate(paid(count: 1), today: today) == last)
		#expect(BillWords.paidDate(paid(count: 2), today: today) == "2 payments, last \(last)")
		#expect(BillWords.paidDate(paid(count: 2, flow: .in), today: today) == "2 deposits, last \(last)")
		#expect(BillWords.paidFoot(paid(count: 1, state: nil), today: today, format: format) == "Deleted", "true of a paycheck or a scheduled transaction too")
		#expect(BillWords.paidFoot(paid(count: 1, state: .paused), today: today, format: format) == "Paused")
		#expect(BillWords.paidFoot(paid(count: 1, state: .ended), today: today, format: format) == "Ended")
		#expect(BillWords.paidFoot(paid(count: 1, next: "2027-01-01"), today: today, format: format) == "Next \(BillWords.day("2027-01-01", today: today))")
		#expect(BillWords.paidFoot(paid(count: 1, next: nil), today: today, format: format) == nil)
	}

	@Test func theDetailsLineShortensTheRepeat() {
		func rule(_ frequency: BillFrequency, every: UInt32 = 1, patterns: Int = 0) -> BillDate {
			let pattern = BillRepeatPattern.day(day: 1)
			return .repeat(repeat: BillRepeat(
				start: "2026-12-01", interval: every, frequency: frequency,
				patterns: Array(repeating: pattern, count: patterns), weekend: nil, end: .never
			))
		}
		#expect(BillWords.short(.once(date: "2026-12-01")) == "Once")
		#expect(BillWords.short(rule(.monthly)) == "Monthly")
		#expect(BillWords.short(rule(.monthly, patterns: 2)) == "Twice a month")
		#expect(BillWords.short(rule(.monthly, every: 3)) == "Every 3 months")
		#expect(BillWords.short(rule(.weekly, every: 2)) == "Every 2 weeks")
		#expect(BillWords.short(rule(.yearly)) == "Yearly")
		#expect(BillWords.short(rule(.daily)) == "Daily")
	}

	@Test func moneyInReadsReceivedAndAMoveReadsFromItsOwnAccountsSide() {
		#expect(card(date: today, flow: .in, postsAmount: 250_000).receives)
		#expect(!card(date: today, flow: .out).receives)
		#expect(card(date: today, flow: .move, postsAmount: 50_000).receives, "the receiving side of a move")
		#expect(!card(date: today, flow: .move, postsAmount: -50_000).receives)
		#expect(card(date: today, flow: .in, postsAmount: -250_000).receives, "money in from an off-budget account still reads Received")
		#expect(BillsModel.receives(250_000) && !BillsModel.receives(-4_500) && !BillsModel.receives(nil))
	}
}
