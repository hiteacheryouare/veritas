import Foundation
import VeritasCore

/// ST-11.1's type names and ST-9.2's sidebar headings, as labels. The
/// sentences, reasons and which labels an account may take come from the core.
public struct AccountLabelGroup: Identifiable, Equatable {
	public let title: String
	public let choices: [AccountLabelChoice]
	public var id: String { title }
}

extension AccountTypeInfo {
	/// ST-11.4: the offered labels grouped under their type titles, in the core's order.
	public var choiceGroups: [AccountLabelGroup] {
		var groups: [AccountLabelGroup] = []
		for choice in choices {
			if let at = groups.firstIndex(where: { $0.title == choice.typeTitle }) {
				groups[at] = AccountLabelGroup(title: groups[at].title, choices: groups[at].choices + [choice])
			} else {
				groups.append(AccountLabelGroup(title: choice.typeTitle, choices: [choice]))
			}
		}
		return groups
	}
}

extension AccountType {
	public var title: String {
		switch self {
		case .cash: "Cash"
		case .credit: "Credit"
		case .investmentOrOtherAsset: "Investment or other asset"
		case .loan: "Loan"
		}
	}

	public var groupTitle: String {
		switch self {
		case .cash: "Cash"
		case .credit: "Credit"
		case .investmentOrOtherAsset: "Investments & Other assets"
		case .loan: "Loans"
		}
	}
}
