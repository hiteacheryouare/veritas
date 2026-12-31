import Testing
import VeritasCore
@testable import VeritasKit

struct BillAndRuleWordsTests {
	let names = BudgetNames(payees: [], accounts: [], categoryGroups: [])
	let format = MoneyFormat()

	@Test func incomeReadsReceived() {
		#expect(BillWords.paid(isIncome: false) == "Paid")
		#expect(BillWords.paid(isIncome: true) == "Received")
		#expect(BillWords.markPaid(isIncome: true) == "Mark Received")
		#expect(BillWords.paidOn(isIncome: true) == "Received on")
		#expect(BillWords.status(.paid, isIncome: true) == "Received")
		#expect(BillWords.status(.paid, isIncome: false) == "Paid")
		#expect(BillWords.status(.due, isIncome: true) == "Due")
	}

	@Test func aBillWithMoreThanTheEditorShowsNeverSaysRule() {
		// PLAN §10: Ryan never sees the word "rule" while creating or editing a bill.
		#expect(BillWords.customParts == "Some settings can't be edited here.")
		let words = [BillWords.customParts] + [BillAmountKind.about, .between].compactMap { BillWords.estimate($0, adds: "40.00", isBill: true) }
		#expect(!words.contains { $0.localizedCaseInsensitiveContains("rule") })
	}

	@Test func postForNamesTheOccurrenceDate() {
		#expect(BillWords.postFor("2026-11-12") == "Post for \(BillWords.day("2026-11-12"))")
	}

	@Test func theNextDatesBreakOnlyBetweenDates() {
		let words = BillWords.nextDates(["2027-01-15", "2027-02-15"])
		#expect(words.split(separator: " ").count == 2, "\(words)")
		#expect(words.contains("\u{00A0}· "))
	}

	@Test func aBillsRuleSaysItsScheduleFromTheCoresBillDate() {
		// The audit's B3: a rule linked to a bill showed Actual's recurrence JSON.
		// The Mac never reads that JSON; the bill's date comes from bills(today:).
		let raw = RuleCondition(field: .date, op: .isApprox, value: .raw(json: #"{"frequency":"monthly"}"#))
		let monthly = BillDate.repeat(repeat: BillRepeat(start: "2026-01-31", interval: 1, frequency: .monthly, patterns: [], weekend: .fridayBefore, end: .afterOccurrences(count: 24)))
		let words = RuleWords.condition(raw, names: .empty, format: MoneyFormat(), schedule: monthly)
		#expect(words.hasSuffix("monthly on the 31st, from Jan 31, 2026, 24 times, a weekend date moves to the Friday before"), "\(words)")
		#expect(!words.contains("{"))
		let yearly = BillDate.repeat(repeat: BillRepeat(start: "2024-02-29", interval: 1, frequency: .yearly, patterns: [], weekend: nil, end: .onDate(date: "2030-12-31")))
		#expect(BillWords.sentence(yearly) == "yearly, from Feb 29, 2024, until Dec 31, 2030")
		#expect(BillWords.sentence(.once(date: "2026-12-05")) == "once, Dec 5, 2026")
		let unknown = RuleWords.condition(raw, names: .empty, format: MoneyFormat())
		#expect(unknown.hasSuffix("a repeating date"), "no bill, still no JSON: \(unknown)")
		#expect(RuleWords.value(.raw(json: "\"{{imported_payee}} via card\""), on: .notes, names: .empty, format: MoneyFormat()) == "\"{{imported_payee}} via card\"", "other raw values are unchanged")
	}

	@Test func aNextDateInALaterYearShowsItsYear() {
		// Fred on M13: yearly from 2024-02-29 next falls on 2028-02-29, which must not read as a near date.
		#expect(BillWords.day("2028-02-29", today: "2026-11-22") == "Feb 29, 2028")
		#expect(BillWords.day("2026-12-03", today: "2026-11-22") == "Dec 3")
		#expect(BillWords.day("2027-01-03", today: "2026-11-22") == "Jan 3, 2027")
	}

	@Test func theEstimateLineFollowsTheAmountKind() {
		#expect(BillWords.estimate(.exact, adds: "90.00", isBill: true) == nil)
		#expect(BillWords.estimate(.about, adds: "90.00", isBill: true) == "We add 90.00, and you correct it when the bill comes.")
		#expect(BillWords.estimate(.between, adds: "2,500.00", isBill: false) == "We add 2,500.00, the middle of the range, and you correct it once you know the real amount.")
	}

	@Test func theSplitSaysTheNextPaymentsPartsAndWhatStaysAsItIs() {
		let offer = { (escrow: Int64, asks: Bool) in BillSplitOffer(whole: 32_000, next: BillNextSplit(interest: 7_410, escrow: escrow, principal: 24_590 - escrow), asks: asks) }
		let recorded = "Payments already recorded aren't split."
		#expect(BillWords.splitLines(offer(0, false), format: format) == ["Next payment: 74.10 interest and 245.90 principal.", recorded])
		#expect(BillWords.splitLines(offer(5_000, true), format: format) == [
			"Next payment: 74.10 interest, 50.00 escrow and 195.90 principal.", "Mark Paid will ask for the interest the first time.", recorded
		])
		#expect(BillWords.splitLines(BillSplitOffer(whole: 32_000, next: nil, asks: true), format: format).count == 2, "no parts to show without a rate")
	}

	@Test func anEmptyPayeeOrCategoryReadsByName() {
		#expect(RuleWords.change(.id(id: nil), on: .category, names: names, format: format) == "Uncategorized")
		#expect(RuleWords.change(.id(id: nil), on: .payee, names: names, format: format) == "No payee")
		#expect(RuleWords.change(.nothing, on: .notes, names: names, format: format) == "No notes")
		#expect(RuleWords.change(.text(text: ""), on: .notes, names: names, format: format) == "No notes")
		#expect(RuleWords.change(.text(text: "Rent"), on: .notes, names: names, format: format) == "\u{201C}Rent\u{201D}")
		#expect(RuleWords.change(.id(id: "household"), on: .category, names: names, format: format) == "household")
	}

	@Test func anEmptyValueReadsInPlainWordsNeverNull() {
		let read = { (condition: RuleCondition) in RuleWords.condition(condition, names: names, format: format) }
		#expect(read(RuleCondition(field: .payee, op: .is, value: .id(id: nil))) == "there's no payee")
		#expect(read(RuleCondition(field: .payee, op: .isNot, value: .raw(json: "null"))) == "there's a payee")
		#expect(read(RuleCondition(field: .notes, op: .is, value: .text(text: ""))) == "there are no notes")
		#expect(read(RuleCondition(field: .category, op: .is, value: .id(id: nil))) == "envelope is \(EnvelopeWords.uncategorized)")
		#expect(RuleWords.action(RuleAction(op: .set, field: .payee, value: .id(id: nil), splitIndex: 0), names: names, format: format) == "clear the payee")
		#expect(RuleWords.action(RuleAction(op: .set, field: .category, value: .id(id: nil), splitIndex: 0), names: names, format: format) == "set envelope to \(EnvelopeWords.uncategorized)")
		#expect(RuleWords.empty(.payee) == "No payee")
	}

	@Test func aBillsRuleLinksToWhatItIsFiledAs() {
		let link = RuleAction(op: .linkSchedule, field: nil, value: .nothing, splitIndex: 0)
		#expect(RuleWords.action(link, names: names, format: format, linking: .paycheck) == "link to this paycheck")
		#expect(RuleWords.action(link, names: names, format: format, linking: .scheduled) == "link to this scheduled transaction")
		#expect(RuleWords.changed(.schedule) == "Linked to")
		#expect(RuleWords.change(.id(id: nil), on: .schedule, names: names, format: format) == "Not linked")
		let linked = { (id: String) in RuleWords.change(.id(id: id), on: .schedule, names: names, schedules: ["s1": "Rent"], format: format) }
		#expect(linked("s1") == "Rent")
		#expect(linked("gone") == "something deleted", "never the raw id")
	}

	@Test func aReconciledRowMovesItsBalanceWhenAmountOrAccountChanges() {
		func row(reconciled: Bool, _ fields: RuleChangedField...) -> RulePreviewRow {
			let changes = fields.map { RuleFieldChange(field: $0, before: .nothing, after: .nothing) }
			let match = RuleMatch(
				transactionId: "tx", parentId: nil, date: "2026-11-01", accountId: "visa", amount: -1_000,
				payeeId: nil, categoryId: nil, notes: nil, changes: changes, splitLines: [], reconciled: reconciled
			)
			return RulePreviewRow(match: match)
		}
		#expect(row(reconciled: true, .amount).movesReconciledBalance)
		#expect(row(reconciled: true, .account).movesReconciledBalance)
		#expect(row(reconciled: true, .category, .account).movesReconciledBalance)
		#expect(!row(reconciled: true, .category, .notes).movesReconciledBalance)
		#expect(!row(reconciled: false, .amount, .account).movesReconciledBalance)
	}

	@Test func theEditorsMenusAreTheCoresRuleChoices() throws {
		let core = try ruleChoices()
		#expect(RuleMenus.conditionFields == core.conditionFields.map(\.field))
		for choice in core.conditionFields {
			#expect(RuleMenus.ops(for: choice.field) == choice.ops.map(\.op), "\(choice.field)")
		}
		#expect(RuleMenus.ops(for: .amountInflow).contains(.isBetween) == false, "inflow drops isBetween, as Actual's editor does")
		#expect(RuleMenus.actions == [
			.set(.category), .set(.payee), .set(.notes), .set(.cleared), .set(.account), .set(.date), .set(.amount),
			.prependNotes, .appendNotes, .deleteTransaction
		])
		#expect(RuleMenus.splitLineActions == core.splitLineFields.map { .set($0.field) })
		#expect(RuleMenus.allocations == [.fixedAmount, .percent, .remainder])
	}

	@Test func aNewConditionOrActionStartsBlankAtTheKindTheCoreAsks() {
		let today = "2026-11-20"
		#expect(RuleMenus.blank(.payee, .oneOf, today: today) == .ids(ids: []))
		#expect(RuleMenus.blank(.importedPayee, .oneOf, today: today) == .texts(texts: []))
		#expect(RuleMenus.blank(.payee, .contains, today: today) == .text(text: ""))
		#expect(RuleMenus.blank(.date, .is, today: today) == .date(date: today))
		#expect(RuleMenus.blank(.amount, .isBetween, today: today) == .amountRange(num1: 0, num2: 0))
		#expect(RuleMenus.blank(.date, .isBetween, today: today) == .dateRange(num1: today, num2: today))
		#expect(RuleMenus.blank(.account, .offBudget, today: today) == .nothing)
		#expect(RuleMenus.blank(.set(.category), line: 0, today: today) == RuleAction(op: .set, field: .category, value: .id(id: nil), splitIndex: 0))
		#expect(RuleMenus.blank(.set(.cleared), line: 0, today: today).value == .bool(value: true))
		#expect(RuleMenus.blank(.appendNotes, line: 0, today: today) == RuleAction(op: .appendNotes, field: nil, value: .text(text: ""), splitIndex: 0))
		#expect(RuleMenus.blank(.deleteTransaction, line: 0, today: today).value == .nothing)
		#expect(RuleMenus.blank(.set(.notes), line: 2, today: today) == RuleAction(op: .set, field: .notes, value: .text(text: ""), splitIndex: 2))
	}

	@Test func aDateRangeReadsAsBothDays() {
		let range = RuleValue.dateRange(num1: "2026-12-31", num2: "2026-12-01")
		#expect(RuleWords.value(range, on: .date, names: .empty, format: MoneyFormat()) == "\(BillWords.day("2026-12-31")) and \(BillWords.day("2026-12-01"))")
	}

	@Test func aTrueOrFalseValueReadsYesOrNo() {
		#expect(RuleWords.value(.bool(value: true), on: .cleared, names: .empty, format: format) == "Yes")
		#expect(RuleWords.value(.bool(value: false), on: .reconciled, names: .empty, format: format) == "No")
	}

	/// Word for word what Actual's `friendlyOp` says, in the rule editor and the report filters alike.
	@Test func operatorsReadAsActualNamesThem() {
		let actual: [(RuleConditionOp, RuleField, String, String)] = [
			(.is, .payee, "is", "rule.ts:86"), (.isNot, .payee, "is not", "rule.ts:88"),
			(.contains, .notes, "contains", "rule.ts:94"), (.doesNotContain, .notes, "does not contain", "rule.ts:102"),
			(.matches, .notes, "matches", "rule.ts:100"),
			(.oneOf, .payee, "one of", "rule.ts:82"), (.notOneOf, .payee, "not one of", "rule.ts:84"),
			(.hasTags, .notes, "has all tags", "rule.ts:96"), (.hasAnyTag, .notes, "has any tag", "rule.ts:98"),
			(.isApprox, .amount, "is about", "rule.ts:90"), (.isBetween, .amount, "is between", "rule.ts:92"),
			(.gt, .amount, "is greater than", "rule.ts:107"), (.gte, .amount, "is at least", "rule.ts:112"),
			(.lt, .amount, "is less than", "rule.ts:117"), (.lte, .amount, "is at most", "rule.ts:122"),
			(.gt, .date, "is after", "rule.ts:105"), (.gte, .date, "is on or after", "rule.ts:110"),
			(.lt, .date, "is before", "rule.ts:115"), (.lte, .date, "is on or before", "rule.ts:120"),
			(.onBudget, .account, "is on budget", "rule.ts:142"), (.offBudget, .account, "is off budget", "rule.ts:144")
		]
		for (op, field, words, source) in actual {
			#expect(RuleWords.op(op, on: field) == words, "reference/actual/packages/desktop-client/src/util/\(source)")
			#expect(FilterWords.op(op, on: field) == words, "reference/actual/packages/desktop-client/src/util/\(source)")
		}
	}

	/// Actual 26.12's editor seeds a range from the day it had, and keeps the
	/// first day when the range goes (`rangeForCondition`, betweenRange.ts).
	@Test func aDateKeepsItsDayWhenItBecomesARangeAndBack() {
		let today = "2026-11-20"
		let day = RuleCondition(field: .date, op: .is, value: .date(date: "2026-12-05"))
		var editing = RuleEditing(id: nil, draft: RuleDraft(stage: .default, conditionsOp: .and, conditions: [day], actions: []))
		editing.setOp(.isBetween, ofCondition: 0, today: today)
		#expect(editing.draft.conditions[0].value == .dateRange(num1: "2026-12-05", num2: "2026-12-05"))
		editing.draft.conditions[0].value = .dateRange(num1: "2026-12-07", num2: "2026-12-01")
		editing.setOp(.gt, ofCondition: 0, today: today)
		#expect(editing.draft.conditions[0].value == .date(date: "2026-12-07"))
		editing.draft.conditions[0].value = .month(month: "2026-12")
		editing.setOp(.isBetween, ofCondition: 0, today: today)
		#expect(editing.draft.conditions[0].value == .dateRange(num1: today, num2: today))
	}

	@Test func choosingTheSameFieldOrOpAgainKeepsWhatWasTyped() {
		let typed = RuleCondition(field: .importedPayee, op: .contains, value: .text(text: "AMZN"))
		var editing = RuleEditing(id: nil, draft: RuleDraft(stage: .default, conditionsOp: .and, conditions: [typed], actions: []))
		editing.setField(.importedPayee, ofCondition: 0, today: "2026-11-20")
		editing.setOp(.contains, ofCondition: 0, today: "2026-11-20")
		#expect(editing.draft.conditions == [typed])
	}
}
