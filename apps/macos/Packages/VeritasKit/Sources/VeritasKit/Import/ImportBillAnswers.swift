import VeritasCore

/// Which rows of a file the person put toward a bill, and what becomes of a rest (LN-5.8). Nothing is paid unless they say so.
public struct ImportBillAnswers: Hashable, Sendable {
	private var taken: Set<UInt32> = []
	private var rests: [UInt32: BillRest] = [:]
	private var sides: [UInt32: LoanSideAnswers] = [:]

	public init() {}

	public func takes(_ row: ImportPreviewRow) -> Bool { row.billOffer != nil && taken.contains(row.index) }
	public mutating func take(_ row: ImportPreviewRow, _ takes: Bool) {
		if takes { taken.insert(row.index) } else { taken.remove(row.index) }
	}

	public func rest(_ row: ImportPreviewRow) -> BillRest { rests[row.index] ?? row.billOffer?.rest ?? .stillDue }
	public mutating func setRest(_ rest: BillRest, for row: ImportPreviewRow) { rests[row.index] = rest }

	public subscript(sides row: ImportPreviewRow) -> LoanSideAnswers {
		get { sides[row.index] ?? LoanSideAnswers() }
		set { sides[row.index] = newValue }
	}

	/// Every loan question on a taken offer has an answer.
	public func isReady(_ row: ImportPreviewRow) -> Bool {
		guard takes(row), let offer = row.billOffer else { return true }
		return self[sides: row].answers(offer.asks)
	}

	func toward(_ row: ImportPreviewRow) -> TowardBill? {
		guard takes(row), let offer = row.billOffer else { return nil }
		return TowardBill(billId: offer.billId, date: offer.date, rest: rest(row), sides: self[sides: row].sides(for: offer.asks))
	}

	mutating func keep(_ rows: Set<UInt32>) { taken.formIntersection(rows) }

	/// One choice for each row the person changed or put toward a bill. Only an added row can pay one.
	func choices(_ rows: [ImportPreviewRow], picked: [UInt32: ImportRowAction]) -> [ImportChoice] {
		rows.compactMap { row in
			let action = picked[row.index] ?? row.defaultAction
			let toward = action == .add ? toward(row) : nil
			guard picked[row.index] != nil || toward != nil else { return nil }
			var existing: String?
			if action == .attach, case .matched(let entered, _) = row.status { existing = entered.transactionId }
			return ImportChoice(row: row.index, action: action, existing: existing, toward: toward)
		}
	}
}
