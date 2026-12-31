import VeritasCore

/// Tax bucket names as docs/finance/tax-buckets.md TAX-2 shows them.
public enum TaxBuckets {
	/// TAX-4: a negative bucket total stays negative, with this neutral note.
	public static let negativeNote = "Refunds and reversals add up to more than what was counted."

	/// TAX-8: under every W-2 income total.
	public static let takeHomeNote = "This total is what was recorded. A paycheck kept as one deposit counts at take-home pay, which is usually less than the wages on your W-2."

	/// The note under a bucket's total, when the core says it's due (contract v16's `negative`).
	public static func note(for total: TaxBucketTotal) -> String? {
		total.negative ? negativeNote : nil
	}

	/// The bucket's TAX-2 id, as the CSVs and `CategoryHistory.taxBucket` spell it.
	public static func id(_ bucket: TaxBucket) -> String {
		switch bucket {
		case .w2Income: "w2_income"
		case .interestIncome: "interest_income"
		case .businessIncome: "business_income"
		case .businessExpense: "business_expense"
		case .charitable: "charitable"
		case .medical: "medical"
		case .education: "education"
		case .hsa: "hsa"
		case .retirementContribution: "retirement_contribution"
		case .taxesWithheld: "taxes_withheld"
		}
	}

	/// Every bucket in TAX-2 order, as menus and pickers list them.
	public static let all: [TaxBucket] = [
		.w2Income, .interestIncome, .businessIncome, .businessExpense, .charitable,
		.medical, .education, .hsa, .retirementContribution, .taxesWithheld
	]

	/// TAX-10's one-line description, for a picker's help.
	public static func description(_ bucket: TaxBucket) -> String {
		switch bucket {
		case .w2Income: "Wages and salary from an employer."
		case .interestIncome: "Interest a bank or lender pays you."
		case .businessIncome: "Money your business or freelance work brought in."
		case .businessExpense: "Money spent running your business or freelance work."
		case .charitable: "Gifts to charities and causes."
		case .medical: "Doctor, dentist, pharmacy and other health care costs."
		case .education: "Tuition, books and other school costs."
		case .hsa: "Money you put into a health savings account."
		case .retirementContribution: "Retirement savings taken out of your paycheck."
		case .taxesWithheld: "Income tax and payroll tax taken out of your paycheck."
		}
	}

	public static let noBucket = "None"
	public static let noBucketDescription = "Not counted in the tax summary."
	public static let notMapped = "No effect"
	public static let notMappedDescription = "Transactions with this tag count in their envelope's tax bucket, if the envelope has one."
	public static let leaveOut = "Leave out"
	public static let unknownBucket = "Unknown bucket"
	public static let submenuTitle = "Tax Bucket"

	/// TAX-10's note for a bucket the core flags as counting the other way from its envelope.
	/// Only an income envelope's flagged bucket counts money out, so the kind says which way.
	public static func oppositeNote(_ bucket: TaxBucket, kind: CategoryKind) -> String {
		let way = kind == .income ? "out" : "in"
		let kindName = switch kind {
		case .income: "income"
		case .expense: "spending"
		case .savings: "savings"
		case .debtPrincipal: "debt paydown"
		}
		return "\(name(bucket)) counts money \(way). This envelope is \(kindName), so its transactions count as negative."
	}

	public static func transactionCount(_ count: UInt64) -> String {
		count == 1 ? "1 transaction" : "\(count) transactions"
	}

	public static func name(_ bucket: TaxBucket) -> String {
		name(id(bucket))
	}

	public static func name(_ id: String) -> String {
		switch id {
		case "w2_income": "W-2 income"
		case "interest_income": "Interest income"
		case "business_income": "Business income"
		case "business_expense": "Business expenses"
		case "charitable": "Charitable giving"
		case "medical": "Medical"
		case "education": "Education"
		case "hsa": "HSA contributions"
		case "retirement_contribution": "Retirement contributions withheld"
		case "taxes_withheld": "Taxes withheld from pay"
		default: id
		}
	}

	/// TAX-8: moving a category's history into one with a different bucket
	/// counts those rows under the target's bucket from then on. Informational;
	/// it never blocks the move.
	public static func mergeWarning(source: String, sourceBucket: String?, target: String, targetBucket: String?) -> String? {
		guard let sourceBucket, sourceBucket != targetBucket else { return nil }
		let tagged = "Transactions tagged for a tax bucket don't change."
		guard let targetBucket else {
			return "\(source) is in the \(name(sourceBucket)) tax bucket and \(target) isn't in one, so its history will stop counting in \(name(sourceBucket)), past years included. \(tagged)"
		}
		return "\(source) is in the \(name(sourceBucket)) tax bucket and \(target) is in \(name(targetBucket)), so its history will count in \(name(targetBucket)), past years included. \(tagged)"
	}
}
