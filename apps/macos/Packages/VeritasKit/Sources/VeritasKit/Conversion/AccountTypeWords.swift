import Foundation
import VeritasCore

/// ST-11.1's type names and ST-9.2's sidebar headings, as labels. The
/// sentences, reasons and which types an account may take come from the core.
public enum AccountTypeWords {
	/// The core's reason line (ST-11.2) for a type the user has set.
	public static let pinnedReason = "Set by you."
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
