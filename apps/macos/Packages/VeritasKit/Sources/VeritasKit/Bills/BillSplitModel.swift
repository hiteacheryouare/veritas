import Foundation
import Observation
import VeritasCore

/// A bill's lines in its editor (LN-16). None for a bill that goes to one place, and exactly one takes the rest.
@MainActor
@Observable
public final class BillSplitModel {
	@MainActor
	@Observable
	public final class Line: Identifiable {
		public nonisolated let id = UUID()
		public fileprivate(set) var target: SplitTarget
		/// The envelope beside an account outside the budget.
		public var categoryID: String? {
			didSet { awaiting = nil }
		}
		/// The accounts whose suggested envelope hasn't been read, unless the person picks one first.
		@ObservationIgnored fileprivate var awaiting: LineEnds?
		public let field: AmountFieldModel
		fileprivate let payeeID: String?
		fileprivate let notes: String?

		fileprivate init(target: SplitTarget, categoryID: String? = nil, field: AmountFieldModel, payeeID: String? = nil, notes: String? = nil) {
			self.target = target
			self.categoryID = categoryID
			self.field = field
			self.payeeID = payeeID
			self.notes = notes
		}

		fileprivate func bill(_ amount: Int64?) -> BillLine {
			switch target {
			case .envelope(let id): BillLine(amount: amount, payeeId: payeeID, categoryId: id, notes: notes)
			case .account(let payee): BillLine(amount: amount, payeeId: payee, categoryId: categoryID, notes: notes)
			}
		}
	}

	public private(set) var lines: [Line] = []
	/// What the other lines leave, while there's one figure to divide.
	public private(set) var rest: Int64?
	public private(set) var problem: String?
	private var restID: UUID?
	@ObservationIgnored private let wasSplit: Bool
	@ObservationIgnored private let model: BillsModel

	public init(lines stored: [BillLine]?, model: BillsModel) {
		self.model = model
		wasSplit = stored?.isEmpty == false
		let accounts = Set(model.names.payees.lazy.filter { $0.transferAccountId != nil }.map(\.id))
		for line in stored ?? [] {
			let moves = line.payeeId.map(accounts.contains) ?? false
			let made = Line(
				target: moves ? .account(payeeID: line.payeeId ?? "") : .envelope(line.categoryId), categoryID: moves ? line.categoryId : nil,
				field: field(line.amount ?? 0), payeeID: moves ? nil : line.payeeId, notes: line.notes
			)
			lines.append(made)
			if line.amount == nil { restID = made.id }
		}
	}

	public var isSplit: Bool { !lines.isEmpty }
	public func isRest(_ line: Line) -> Bool { line.id == restID }

	private func field(_ amount: Int64) -> AmountFieldModel {
		AmountFieldModel(amount: amount, style: model.numberStyle, reader: model.reader)
	}

	/// The envelope the bill had takes the rest, over an empty line.
	public func start(envelope: String?) {
		let first = Line(target: .envelope(envelope), field: field(0))
		lines = [first, Line(target: .envelope(nil), field: field(0))]
		restID = first.id
	}

	public func add() { lines.append(Line(target: .envelope(nil), field: field(0))) }

	/// The line that took the rest keeps the figure it showed, and waits for one when it had none.
	public func takeRest(_ line: Line) {
		guard line.id != restID else { return }
		if let old = lines.first(where: isRest) { old.field.type(rest.map { model.reader.editText($0, style: model.numberStyle) } ?? "") }
		restID = line.id
	}

	/// The last line left, once the bill goes to one place again.
	public func remove(_ line: Line) -> BillLine? {
		lines.removeAll { $0.id == line.id }
		if line.id == restID { restID = lines.first?.id }
		guard lines.count == 1 else { return nil }
		defer { lines = [] }
		return lines[0].bill(nil)
	}

	/// An account outside the budget opens on the envelope the core suggests.
	public func choose(_ target: SplitTarget, for line: Line, account: String?, isIncome: Bool) async {
		line.target = target
		line.categoryID = nil
		guard case .account(let payee) = target, let account, let other = model.names.payees.first(where: { $0.id == payee })?.transferAccountId else { return }
		line.awaiting = LineEnds(own: account, other: other, receives: isIncome)
		await suggestEnvelope(for: line)
	}

	/// False when the core couldn't say, which leaves the line waiting.
	@discardableResult
	private func suggestEnvelope(for line: Line) async -> Bool {
		guard let ends = line.awaiting else { return true }
		let found = await model.workspace.suggestedEnvelope(ends)
		guard line.awaiting == ends else { return line.awaiting == nil }
		guard let found else { return false }
		line.categoryID = found.id
		return true
	}

	/// What the figure for the rest is read from.
	public var key: [AnyHashable] { [restID, lines.map(\.field.text)] }

	public func refresh(total: Int64?) async {
		guard let total, let at = lines.firstIndex(where: isRest) else {
			rest = nil
			return
		}
		var values: [BillPaymentLine] = []
		for line in lines {
			let amount = isRest(line) ? 0 : await line.field.peek() ?? 0
			values.append(BillPaymentLine(amount: amount, payeeId: nil, categoryId: nil, notes: nil, loanAccountId: nil, part: nil))
		}
		let shown = values
		let figured = try? await Core.run { try changeBillLine(lines: shown, restLine: UInt32(at), total: total, change: .line(at: UInt32(at), amount: 0)) }
		guard !Task.isCancelled else { return }
		rest = figured?[at].amount
	}

	/// Puts the lines in the draft: empty when they've been taken away. False when one can't be read, with `problem` set for a figure.
	public func write(to draft: inout BillDraft) async -> Bool {
		problem = nil
		guard isSplit else {
			draft.lines = wasSplit ? [] : nil
			return true
		}
		var out: [BillLine] = []
		for line in lines {
			guard await suggestEnvelope(for: line) else { return false }
			if isRest(line) {
				out.append(line.bill(nil))
				continue
			}
			guard let amount = await line.field.commit() else {
				problem = line.field.problem
				return false
			}
			out.append(line.bill(amount))
		}
		draft.lines = out
		draft.categoryId = nil
		return true
	}
}
