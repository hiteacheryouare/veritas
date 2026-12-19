import VeritasCore

/// What a rule sentence's value fields read: names for ids, and how amounts
/// are written and read. The rules editor and the bill editor's extra
/// settings share the same rows over it.
@MainActor
public protocol RuleValueContext: AnyObject {
	var names: BudgetNames { get }
	var format: MoneyFormat { get }
	var numberStyle: NumberStyle { get }
	var reader: any AmountReader { get }
}

extension RulesModel: RuleValueContext {}
extension BillsModel: RuleValueContext {}
