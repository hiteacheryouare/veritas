public enum WorkspaceSheet: String, Identifiable, Sendable {
	case addTransaction
	case moveMoney
	case newBill
	case manageTags
	case integrityReport
	case shareWithAI

	public var id: Self { self }

	public var title: String {
		switch self {
		case .addTransaction: "Add transaction"
		case .moveMoney: "Move money"
		case .newBill: "New bill"
		case .manageTags: "Tags"
		case .integrityReport: "Integrity report"
		case .shareWithAI: "Share with an AI"
		}
	}
}
