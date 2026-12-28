import VeritasCore

/// Which rows of a file the person put toward a bill, and what becomes of a rest (LN-5.8). Nothing is paid unless they say so.
public struct ImportBillAnswers: Hashable, Sendable {
	/// The offer an answer was given to. The file read again can offer the same row another bill, which hasn't been answered.
	private struct Offer: Hashable, Sendable {
		let row: UInt32
		let billID: String
		let date: String

		init?(_ row: ImportPreviewRow) {
			guard let offer = row.billOffer else { return nil }
			self.row = row.index
			billID = offer.billId
			date = offer.date
		}
	}

	private var taken: Set<Offer> = []
	private var rests: [Offer: BillRest] = [:]
	private var sides: [Offer: LoanSideAnswers] = [:]

	public init() {}

	public func takes(_ row: ImportPreviewRow) -> Bool { Offer(row).map(taken.contains) ?? false }
	public mutating func take(_ row: ImportPreviewRow, _ takes: Bool) {
		guard let offer = Offer(row) else { return }
		if takes { taken.insert(offer) } else { taken.remove(offer) }
	}

	public func rest(_ row: ImportPreviewRow) -> BillRest { Offer(row).flatMap { rests[$0] } ?? row.billOffer?.rest ?? .stillDue }
	public mutating func setRest(_ rest: BillRest, for row: ImportPreviewRow) {
		if let offer = Offer(row) { rests[offer] = rest }
	}

	public subscript(sides row: ImportPreviewRow) -> LoanSideAnswers {
		get { Offer(row).flatMap { sides[$0] } ?? LoanSideAnswers() }
		set { if let offer = Offer(row) { sides[offer] = newValue } }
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

	/// Forgets the answers to offers these rows don't make.
	mutating func keep(_ rows: [ImportPreviewRow]) {
		let offers = Set(rows.compactMap(Offer.init))
		taken.formIntersection(offers)
		rests = rests.filter { offers.contains($0.key) }
		sides = sides.filter { offers.contains($0.key) }
	}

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
