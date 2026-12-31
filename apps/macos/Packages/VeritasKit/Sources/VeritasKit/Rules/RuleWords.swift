import Foundation
import VeritasCore

// Adapted from Actual (MIT): desktop-client/src/util/rule.ts.

/// The words of a rule sentence, as Actual's rules page reads them
/// (desktop-client/src/util/rule.ts).
public enum RuleWords {
	/// Under the list "Apply to existing" shows once the rows aren't the ones someone was about to apply.
	static func changedWhileOpen(isEmpty: Bool) -> String {
		isEmpty
			? "Your transactions changed while this was open, and this rule no longer matches any of them, so we haven't applied anything."
			: "Your transactions changed while this was open, so we haven't applied anything. Look over the updated list above before you apply again."
	}

	public static func field(_ field: RuleField) -> String {
		switch field {
		case .importedPayee: "imported payee"
		case .payee: "payee"
		case .payeeName: "payee (name)"
		case .account: "account"
		case .category: "envelope"
		case .categoryGroup: "envelope group"
		case .notes: "notes"
		case .amount: "amount"
		case .amountInflow: "amount (inflow)"
		case .amountOutflow: "amount (outflow)"
		case .date: "date"
		case .cleared: "cleared"
		case .reconciled: "reconciled"
		case .transfer: "transfer"
		case .parent: "parent"
		case .saved: "saved filter"
		}
	}

	public static func op(_ op: RuleConditionOp, on field: RuleField) -> String {
		let isDate = field == .date
		switch op {
		case .is: return "is"
		case .isNot: return "is not"
		case .contains: return "contains"
		case .doesNotContain: return "does not contain"
		case .matches: return "matches"
		case .oneOf: return "one of"
		case .notOneOf: return "not one of"
		case .hasTags: return "has all tags"
		case .hasAnyTag: return "has any tag"
		case .isApprox: return "is about"
		case .isBetween: return "is between"
		case .gt: return isDate ? "is after" : "is greater than"
		case .gte: return isDate ? "is on or after" : "is at least"
		case .lt: return isDate ? "is before" : "is less than"
		case .lte: return isDate ? "is on or before" : "is at most"
		case .onBudget: return "is on budget"
		case .offBudget: return "is off budget"
		case .and: return "and"
		}
	}

	/// Actual stores and shows `true` and `false`; we show Yes and No and store what Actual does.
	public static func yesOrNo(_ flag: Bool) -> String { flag ? "Yes" : "No" }

	public static func action(_ op: RuleActionOp) -> String {
		switch op {
		case .set: "set"
		case .prependNotes: "prepend to notes"
		case .appendNotes: "append to notes"
		case .linkSchedule: link(nil)
		case .deleteTransaction: "delete transaction"
		case .setSplitAmount: "allocate"
		}
	}

	public static func action(_ kind: RuleMenus.ActionKind) -> String {
		switch kind {
		case .set(let field): "set \(Self.field(field))"
		case .prependNotes: action(RuleActionOp.prependNotes)
		case .appendNotes: action(RuleActionOp.appendNotes)
		case .deleteTransaction: action(RuleActionOp.deleteTransaction)
		}
	}

	/// Actual's allocation menu (desktop-client/src/util/rule.ts).
	public static func allocation(_ allocation: RuleMenus.Allocation) -> String {
		switch allocation {
		case .fixedAmount: "a fixed amount"
		case .percent: "a fixed percent of the remainder"
		case .remainder: "an equal portion of the remainder"
		}
	}

	/// A condition as the rules list reads it: `imported payee contains "AMZN"`.
	/// A bill's date condition holds Actual's recurrence, which only the core
	/// reads: `schedule` is the bill's own date from `bills(today:)`, said as the Bills screen says it.
	public static func condition(_ condition: RuleCondition, names: BudgetNames, format: MoneyFormat, schedule: BillDate? = nil) -> String {
		let words = "\(field(condition.field)) \(op(condition.op, on: condition.field))"
		if condition.field == .date, case .raw = condition.value, let schedule {
			return "\(words) \(BillWords.sentence(schedule))"
		}
		if isEmpty(condition.value), condition.op == .is || condition.op == .isNot {
			if condition.field == .category { return "\(words) \(EnvelopeWords.uncategorized)" }
			if let phrase = thereIs(condition.field, isNot: condition.op == .isNot) { return phrase }
		}
		let shown = value(condition.value, on: condition.field, names: names, format: format)
		return shown.isEmpty ? words : "\(words) \(shown)"
	}

	/// An action as the rules list reads it, after Actual's ActionExpression.
	/// `linking` is where a bill's rule is filed, so its link action names what it links to.
	public static func action(_ action: RuleAction, names: BudgetNames, format: MoneyFormat, linking: BillFiling? = nil) -> String {
		switch action.op {
		case .set:
			let field = action.field
			if isEmpty(action.value), let field, [RuleField.payee, .payeeName, .importedPayee, .notes].contains(field) {
				return "clear the \(Self.field(field))"
			}
			return "set \(field.map { Self.field($0) } ?? "") to \(value(action.value, on: field, names: names, format: format))"
		case .prependNotes, .appendNotes:
			return "\(Self.action(action.op)) \(value(action.value, on: .notes, names: names, format: format))"
		case .linkSchedule:
			return link(linking)
		case .deleteTransaction:
			return Self.action(action.op)
		case .setSplitAmount:
			let allocation = RuleMenus.Allocation(action.value)
			let words = "\(Self.action(action.op)) \(Self.allocation(allocation))"
			return allocation == .remainder ? words : "\(words): \(value(action.value, on: .amount, names: names, format: format))"
		}
	}

	/// Links a transaction to the bill, paycheck or scheduled transaction the rule belongs to.
	static func link(_ filing: BillFiling?) -> String {
		guard let filing else { return "link to its bill, paycheck or scheduled transaction" }
		return "link to this \(BillWords.filing(filing).lowercased())"
	}

	/// What an empty payee, account or envelope reads as on its own, in a picker or a preview.
	public static func empty(_ field: RuleField?) -> String {
		switch field {
		case .payee, .payeeName: "No payee"
		case .importedPayee: "No imported payee"
		case .account: "No account"
		case .category: EnvelopeWords.uncategorized
		case .categoryGroup: "No envelope group"
		case .notes: "No notes"
		default: "Nothing"
		}
	}

	/// "there's no payee", or "there's a payee" for `is not`: a condition on an empty value, which Actual stores as null.
	private static func thereIs(_ field: RuleField, isNot: Bool) -> String? {
		let some: String
		switch field {
		case .payee, .payeeName: some = "a payee"
		case .importedPayee: some = "an imported payee"
		case .account: some = "an account"
		case .categoryGroup: some = "an envelope group"
		case .notes: return isNot ? "there are notes" : "there are no notes"
		default: return nil
		}
		return isNot ? "there's \(some)" : "there's no \(some.split(separator: " ", maxSplits: 1).last ?? "")"
	}

	/// A whole rule: each condition with its lead word, then what it does, a split's parts on one line each.
	public static func sentence(
		_ rule: RuleSentence, names: BudgetNames, format: MoneyFormat, schedule: BillDate? = nil, filing: BillFiling? = nil
	) -> (conditions: [String], actions: [String]) {
		let conditions = rule.conditions.enumerated().map { index, condition in
			let lead = index == 0 ? "When" : rule.conditionsOp == .or ? "or" : "and"
			return "\(lead) \(Self.condition(condition, names: names, format: format, schedule: schedule))"
		}
		let words = { (action: RuleAction) in Self.action(action, names: names, format: format, linking: filing) }
		let splits = Set(rule.actions.map(\.splitIndex).filter { $0 > 0 }).sorted().map { line in
			let parts = rule.actions.filter { $0.splitIndex == line }
			let ordered = parts.filter { $0.op == .setSplitAmount } + parts.filter { $0.op != .setSplitAmount }
			return "split \(line): " + ordered.map(words).joined(separator: ", ")
		}
		return (conditions, rule.actions.filter { $0.splitIndex == 0 }.map(words) + splits)
	}

	public static let search = "Search rules"
	public static func noMatch(_ query: String) -> String { "No rule matches \u{201C}\(query)\u{201D}." }
	public static let stages = "Stages"
	/// Beside the Rules page's first stage and the editor's Stage row. Actual runs every Before rule,
	/// then Default, then After (`rankRules`, server/rules/rule-utils.ts:87), each on what the last one left.
	public static let stagesExplained = "Every Before rule runs first, then Default, then After, so a later rule can change what an earlier one set."

	/// The Rules page's group headers, in the order Actual runs the stages.
	public static func stage(_ stage: RuleStage) -> String {
		switch stage {
		case .pre: "Before"
		case .default: "Default"
		case .post: "After"
		}
	}

	public static func changed(_ field: RuleChangedField) -> String {
		switch field {
		case .account: "Account"
		case .date: "Date"
		case .amount: "Amount"
		case .payee: "Payee"
		case .category: "Envelope"
		case .notes: "Notes"
		case .importedPayee: "Imported payee"
		case .cleared: "Cleared"
		case .reconciled: "Reconciled"
		case .schedule: "Linked to"
		case .deleted: "Deleted"
		}
	}

	/// One side of an apply preview's change. An empty payee or envelope
	/// reads "No payee" or "Uncategorized", so a line reads "Uncategorized → Household".
	public static func change(_ value: RuleValue, on changed: RuleChangedField, names: BudgetNames, schedules: [String: String] = [:], format: MoneyFormat) -> String {
		if isEmpty(value) {
			switch changed {
			case .payee: return "No payee"
			case .category: return EnvelopeWords.uncategorized
			case .notes: return "No notes"
			case .importedPayee: return "No imported payee"
			case .schedule: return "Not linked"
			default: return "nothing"
			}
		}
		if changed == .schedule, case .id(let id?) = value { return schedules[id] ?? "something deleted" }
		let words = Self.value(value, on: field(of: changed), names: names, format: format)
		return words.isEmpty ? "nothing" : words
	}

	private static func isEmpty(_ value: RuleValue) -> Bool {
		switch value {
		case .id(.none), .nothing: true
		case .text(let text): text.isEmpty
		case .raw(let json): json == "null"
		default: false
		}
	}

	/// The field a changed column names, so its ids read as names.
	public static func field(of changed: RuleChangedField) -> RuleField? {
		switch changed {
		case .account: .account
		case .date: .date
		case .amount: .amount
		case .payee: .payee
		case .category: .category
		case .notes: .notes
		case .importedPayee: .importedPayee
		case .cleared: .cleared
		case .reconciled: .reconciled
		case .schedule, .deleted: nil
		}
	}

	/// A value as the sentence shows it. Ids read as names.
	public static func value(_ value: RuleValue, on field: RuleField?, names: BudgetNames, format: MoneyFormat) -> String {
		switch value {
		case .id(let id):
			guard let id else { return field == .category ? EnvelopeWords.uncategorized : "nothing" }
			return name(id, on: field, names: names) ?? id
		case .ids(let ids): return ListFormatter.localizedString(byJoining: ids.map { name($0, on: field, names: names) ?? $0 })
		case .text(let text): return "\u{201C}\(text)\u{201D}"
		case .texts(let texts): return ListFormatter.localizedString(byJoining: texts.map { "\u{201C}\($0)\u{201D}" })
		case .amount(let amount): return format.amount(amount)
		case .amountRange(let first, let second): return "\(format.amount(first)) and \(format.amount(second))"
		case .date(let date): return BillWords.day(date)
		case .dateRange(let first, let second): return "\(BillWords.day(first)) and \(BillWords.day(second))"
		case .month(let month): return Month(date: month).map(ReportPeriod.monthYear) ?? month
		case .year(let year): return String(year)
		case .bool(let flag): return yesOrNo(flag)
		case .percent(let percent): return (percent / 100).formatted(.percent.precision(.fractionLength(0...2)))
		case .nothing: return ""
		case .template(let template): return "the template \u{201C}\(template)\u{201D}"
		case .formula(let formula): return "the formula \u{201C}\(formula)\u{201D}"
		case .raw(let json): return field == .date ? "a repeating date" : json == "null" ? "nothing" : json
		}
	}

	private static func name(_ id: String, on field: RuleField?, names: BudgetNames) -> String? {
		switch field {
		case .payee: names.payee(id)
		case .account: names.account(id)
		case .category: names.category(id)
		case .categoryGroup: names.categoryGroup(id)
		default: nil
		}
	}
}

