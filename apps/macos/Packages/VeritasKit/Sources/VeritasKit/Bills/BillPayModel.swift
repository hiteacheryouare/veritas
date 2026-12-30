import Foundation
import Observation
import VeritasCore

/// An envelope that a loan's principal goes to, and how much when only one amount can be meant.
public struct PrincipalToBudget: Equatable, Sendable {
	public let envelope: String
	public let amount: Int64?

	public init(envelope: String, amount: Int64?) {
		(self.envelope, self.amount) = (envelope, amount)
	}
}

/// Mark Paid, in its popover or its takeover: what an amount pays, what it leaves short and
/// how it divides, all as the core works it out (docs/finance/loans.md LN-5.4, LN-16).
@MainActor
@Observable
public final class BillPayModel: Identifiable {
	/// One of the payment's lines. The one that takes the rest and a loan's principal are never typed.
	@MainActor
	@Observable
	public final class Line: Identifiable {
		public nonisolated let id: Int
		public fileprivate(set) var value: BillPaymentLine
		public let field: AmountFieldModel?
		/// The core's figure, which the person hasn't touched.
		public fileprivate(set) var isOurs = true
		/// The person chose its envelope.
		fileprivate var isPicked = false
		/// The figure the person typed, for as long as the line has it.
		fileprivate var typed: Int64?

		fileprivate init(id: Int, value: BillPaymentLine, field: AmountFieldModel?) {
			self.id = id
			self.value = value
			self.field = field
		}

		public var isPrincipal: Bool { value.loanAccountId != nil && value.part == nil }
	}

	/// What goes to one loan, or the bill's other lines together.
	@MainActor
	public struct Section: Identifiable {
		public let loanAccountID: String?
		public let lines: [Line]
		/// The loan's whole share, when it's typed.
		public let share: AmountFieldModel?
		public let takesRest: Bool
		public nonisolated var id: String { loanAccountID ?? "" }
		public var total: Int64 { lines.reduce(0) { $0 + $1.value.amount } }
	}

	/// As it was when Mark Paid opened: a payment pays that date and no other (docs/finance/bills.md BL-6 rule 10).
	public let card: BillCard
	public let amount: AmountFieldModel
	public var date: Date
	public var rest: BillRest
	public var budgetsPrincipal = false
	public var sides = LoanSideAnswers()
	public private(set) var preview: BillPaymentPreview?
	/// What it would do with only the interest that is new, once some was counted twice.
	public private(set) var previewWithout: BillPaymentPreview?
	public private(set) var lines: [Line] = []
	/// Every figure on screen has been read, so what's shown is what would be saved.
	public private(set) var isCurrent = false
	/// The person changed a line, so the lines are theirs and only the rest moves with the amount.
	public private(set) var hasOwnLines = false
	private var shares: [String: AmountFieldModel] = [:]
	/// What the person typed into each, by its loan.
	private var typedShares: [String: String] = [:]
	private var total: Int64 = 0
	/// What `preview` answers, with the lines it filled in.
	@ObservationIgnored private var answered: [AnyHashable]?
	/// The budget's `changeCount` when `preview` was read.
	private var previewedAt = 0
	/// Why the core wouldn't say what this pays, such as a date that has moved on.
	private var refusal: (any Error)?
	@ObservationIgnored private let newestRead: NewestRead
	/// It's being written or has been, so the budget's own change isn't one to read.
	@ObservationIgnored private var isWriting = false
	@ObservationIgnored private let model: BillsModel

	public init(card: BillCard, model: BillsModel) {
		self.card = card
		self.model = model
		newestRead = NewestRead(model.workspace)
		amount = AmountFieldModel(amount: abs(card.postsAmount ?? 0), style: model.numberStyle, reader: model.reader)
		date = CivilDate.date(model.today) ?? AppClock.shared.now
		rest = card.receives ? .thatsAll : .stillDue
	}

	public var format: MoneyFormat { model.format }
	public var names: BudgetNames { model.names }
	public var interestWords: InterestWords { InterestWords(model.workspace) }

	/// The view reads the payment again whenever this changes.
	public var key: [AnyHashable] {
		[
			amount.text, date, rest, sides, budgetsPrincipal, lines.map(\.value.categoryId), lines.map { $0.field?.text }, shares.mapValues(\.text),
			model.workspace.changeCount
		]
	}

	/// What the person typed or picked. What the core filled in is among the lines instead, because it can change it.
	private var form: [AnyHashable] {
		var typed: [Int: String] = [:], picked: [Int: String?] = [:], split: [String: String] = [:]
		for line in lines {
			let figure = magnitude(line.value.amount)
			if let field = line.field, line.typed == figure || field.text != text(line.value.amount) { typed[line.id] = field.text }
			if line.isPicked { picked[line.id] = line.value.categoryId }
		}
		for section in sections {
			if let loan = section.loanAccountID, let share = section.share, typedShares[loan] == share.text || share.text != text(section.total) { split[loan] = share.text }
		}
		return [amount.text, date, rest, sides, budgetsPrincipal, typed, picked, split]
	}

	public var sections: [Section] {
		var order: [String?] = []
		for line in lines where !order.contains(line.value.loanAccountId) { order.append(line.value.loanAccountId) }
		return order.map { loan in
			let own = lines.filter { $0.value.loanAccountId == loan }
			let takesRest = preview?.restLine.map { rest in own.contains { $0.id == Int(rest) } } ?? false
			return Section(loanAccountID: loan, lines: own, share: loan.flatMap { shares[$0] }, takesRest: takesRest)
		}
	}

	/// A loan's group names it and shows its share when the payment goes anywhere else too.
	public var showsShares: Bool { sections.count > 1 }

	public func isRest(_ line: Line) -> Bool { preview?.restLine == UInt32(line.id) }

	/// Interest we worked out, unless it's all of the payment.
	public func isEstimate(_ line: Line) -> Bool {
		line.value.part == .interest && line.isOurs && line.value.amount != 0 && line.value.amount != total
	}

	/// No earlier payment says what this loan's escrow is, so the person has to (LN-3).
	public func needsStatement(_ line: Line) -> Bool {
		line.value.part == .escrow && line.value.categoryId == nil && line.value.amount == 0
	}

	/// The figures under a line are still waiting on one the person has to give.
	public func isWaiting(_ section: Section) -> Bool {
		section.lines.contains { $0.field?.text.trimmingCharacters(in: .whitespaces).isEmpty == true }
	}

	/// The dates it pays, when it isn't plainly the one date the card shows.
	public var namedDates: [String] {
		guard let preview, preview.pays.count > 1 || card.missedCount + (card.dueToday ? 1 : 0) > 1 else { return [] }
		return preview.pays.map(\.date)
	}

	public var canSave: Bool { canSave(preview) }
	public var canUseNewInterest: Bool { canSave(previewWithout) }
	/// A press of Mark Paid does something: it pays, or says why it can't.
	public var takesPress: Bool {
		guard model.workspace.readOnly == nil else { return false }
		if canSave || isRefused { return true }
		if let missing { return !missing.isShown }
		return preview != nil && !isCurrent
	}

	private func canSave(_ preview: BillPaymentPreview?) -> Bool {
		guard model.workspace.readOnly == nil, isCurrent, let preview, preview.problem == nil, sides.answers(preview.asks) else { return false }
		if card.divides, typedFields.contains(where: \.isBlank) { return false }
		return over(preview) == nil
	}

	/// The loans whose interest was already counted when we added it. The answer is the footer, as in Move money (design/layouts.md §23).
	public var countedTwice: [BillInterestTwice] { preview?.countedTwice ?? [] }

	/// What a loan's own group warns about.
	public func warning(for section: Section) -> String? {
		guard let loan = section.loanAccountID, let twice = countedTwice.first(where: { $0.loanAccountId == loan }) else { return nil }
		return interestWords.countedTwice(twice.twice, of: twice.interest)
	}

	public var linesToRead: LinesToRead {
		var all = LinesToRead(
			warnings: Dictionary(uniqueKeysWithValues: countedTwice.map { ($0.loanAccountId, interestWords.countedTwice($0.twice, of: $0.interest)) }),
			notes: filled
		)
		(all.form, all.readAt, all.missing) = (form, previewedAt, missing)
		return all
	}

	/// The first thing that keeps a payment with lines from being saved. The core says it for one without.
	private var missing: LinesToRead.Missing? {
		guard card.divides, let preview, model.workspace.readOnly == nil else { return nil }
		if let blank = lines.first(where: { $0.field?.isBlank == true }), needsStatement(blank) { return .init(BillWords.firstEscrow, isShown: true) }
		if typedFields.contains(where: \.isBlank) { return .init(AmountFieldModel.blank) }
		if let problem = preview.problem { return .init(problem, isShown: hasOwnLines) }
		if let question = preview.asks.first(where: { sides[$0] == nil }) { return .init(BillWords.chooseTransaction(in: question.loanName)) }
		return over(preview).map { .init(BillWords.linesComeToMore(format.currencyMagnitudeRoundedUp($0), isIncome: card.receives)) }
	}

	/// The rest, when the other lines come to more than the payment.
	private func over(_ preview: BillPaymentPreview) -> Int64? {
		guard let rest = preview.restLine.map(Int.init), preview.lines.indices.contains(rest) else { return nil }
		let amount = preview.lines[rest].amount
		return amount == 0 || amount.signum() == total.signum() ? nil : amount
	}

	/// Every amount and envelope the person didn't type or choose, which another change to the budget can move.
	private var filled: [String: LinesToRead.Note?] {
		var notes: [String: LinesToRead.Note?] = ["budget": budgetNote(principalToBudget)]
		for line in lines {
			let (value, row) = (line.value, name(of: line)), amount = magnitude(value.amount)
			if line.typed != amount {
				notes["amount.\(line.id)"] = isEstimate(line)
					? .init(value.amount, says: "\(row) \(interestWords.about(abs(value.amount)))") : .filled(value.amount, row, format.amount(amount), isLeftOver: card.divides && isRest(line))
			}
			notes["envelope.\(line.id)"] = .filled([value.categoryId, value.payeeId, value.notes], row, names.category(value.categoryId))
		}
		return notes
	}

	private func budgetNote(_ budgeted: [PrincipalToBudget]) -> LinesToRead.Note? {
		budgetsPrincipal && !budgeted.isEmpty ? .init(BillWords.budget(budgeted, format: format)) : nil
	}

	private func name(of line: Line) -> String {
		let value = line.value
		if value.loanAccountId != nil { return BillWords.part(value.part) }
		return names.payees.first { $0.id == value.payeeId && $0.transferAccountId != nil }?.name ?? value.notes ?? BillWords.split
	}

	/// The principal the checkbox budgets. While interest is counted twice the two answers can put different
	/// amounts in an envelope, and then neither is named.
	public var principalToBudget: [PrincipalToBudget] {
		guard let preview else { return [] }
		guard let previewWithout else { return budgeted(by: preview) }
		let (typed, without) = (asked(preview), asked(previewWithout))
		let all = without + typed.filter { one in !without.contains { $0.categoryId == one.categoryId } }
		return all.map { one in
			let isSame = [typed, without].allSatisfy { $0.contains { $0.categoryId == one.categoryId && $0.asked == one.asked } }
			return PrincipalToBudget(envelope: one.categoryName, amount: isSame ? one.asked : nil)
		}
	}

	private func asked(_ preview: BillPaymentPreview) -> [PrincipalFunding] { preview.funding.filter { $0.asked > 0 } }
	private func budgeted(by preview: BillPaymentPreview) -> [PrincipalToBudget] {
		asked(preview).map { PrincipalToBudget(envelope: $0.categoryName, amount: $0.asked) }
	}

	/// The core refused what's typed. Saving it says why.
	public var isRefused: Bool { refusal != nil }

	/// Why the lines can't be saved, once the person has changed one or tried to save one that can't be read.
	public var linesProblem: String? { typedFields.lazy.compactMap(\.problem).first ?? (hasOwnLines ? preview?.problem : nil) }

	private var typedFields: [AmountFieldModel] { lines.compactMap(\.field) + sections.compactMap(\.share) }

	public func choose(envelope: String?, for line: Line) {
		line.value.categoryId = envelope
		line.isPicked = true
		hasOwnLines = true
	}

	/// Asks again when anything differs from what the figures on screen already answer.
	public func follow() async {
		guard !isWriting, !isCurrent || answered != key else { return }
		await refresh()
	}

	/// Reads what's typed and asks the core what it would do. A read a later one has overtaken changes nothing.
	public func refresh() async {
		isCurrent = false
		refusal = nil
		await newestRead { await self.read(isOvertaken: $0) }
	}

	private func read(isOvertaken: () -> Bool) async {
		let asking = key, change = model.workspace.changeCount
		guard let typed = await amount.peek(), !isOvertaken() else { return }
		let signed = model.signed(abs(typed), for: card)
		if hasOwnLines, signed != total, !(await rebalance(to: signed, isOvertaken: isOvertaken)) { return }
		total = signed
		guard await readLines(isOvertaken: isOvertaken), !isOvertaken() else { return }
		let asked = payment(lines: hasOwnLines ? lines.map(\.value) : nil)
		let today = model.today
		// A refusal here is an amount still being typed. Saving it says why.
		let answer = await model.workspace.attempt { try await $0.billPaymentPreview(asked, today: today) }
		guard !isOvertaken() else { return }
		if case .failure(let error)? = answer { refusal = error }
		guard case .success(let shown)? = answer else { return }
		var without: BillPaymentPreview?
		if let lines = shown.linesWithout {
			let using = payment(lines: lines)
			if case .success(let found)? = await model.workspace.attempt({ try await $0.billPaymentPreview(using, today: today) }) { without = found }
			guard !isOvertaken() else { return }
		}
		(preview, previewWithout, previewedAt) = (shown, without, change)
		let isUnchanged = key == asking
		if !hasOwnLines { adopt(shown) }
		answered = isUnchanged ? key : nil
		isCurrent = !lines.contains { $0.field?.text.trimmingCharacters(in: .whitespaces).isEmpty == true }
	}

	/// Pays with only the interest that is new, and the rest of it under principal.
	public func saveUsingNewInterest(having read: LinesToRead, saved: @escaping BillsModel.SavedStep = { _ in }) async -> Bool {
		if !canUseNewInterest {
			guard await model.workspace.checked({ await typed() }, by: refresh) != nil else { return false }
			guard canUseNewInterest else {
				if missing != nil { linesToRead.stops(read) }
				return false
			}
		}
		guard let new = preview?.linesWithout, !linesToRead.hasNew(since: read) else { return false }
		hasOwnLines = true
		take(new)
		// The button named what is new, and the rest of the payment follows from it.
		let follows = filled.merging(["budget": budgetNote(previewWithout.map(budgeted) ?? [])]) { $1 }
		var following = read.with(LinesToRead(notes: follows))
		following.form = form
		read.press?.follow(following)
		return await save(having: following, saved: saved)
	}

	/// Pays what's on screen, once the core has said what that does. A refusal lands in the bill's problem.
	/// Interest counted twice is saved only once the person has seen it, so `read` is what was on screen when they pressed it.
	public func save(having read: LinesToRead, saved: @escaping BillsModel.SavedStep = { _ in }) async -> Bool {
		// One figure can move another, which is checked again as well.
		guard await model.workspace.checked({ await typed() }, by: refresh) != nil else { return false }
		if let refusal {
			await model.refuse(card.billId, refusal)
			return false
		}
		// The popover has nowhere to show why it can't be saved, so the core says it.
		guard !linesToRead.stops(read), canSave || (!card.divides && isCurrent) else { return false }
		isWriting = true
		let isPaid = await model.pay(payment(lines: lines.isEmpty ? nil : lines.map(\.value)), for: card, saved: saved)
		guard !isPaid else { return true }
		isWriting = false
		await follow()
		return false
	}

	/// Everything the payment is made from, or `nil` with a problem at the field that can't be read. One left blank waits for its figure.
	private func typed() async -> [AnyHashable]? {
		guard await amount.commit() != nil else { return nil }
		for field in typedFields where !field.isBlank {
			guard await field.commit() != nil else { return nil }
		}
		return key + [payment(lines: lines.map(\.value))]
	}

	/// What the principal got in its envelopes, when the person asked for that and To Budget had less (DEBT-6 A.6).
	public var fundingShort: [PrincipalFunding] {
		budgetsPrincipal ? preview?.funding.filter { $0.budgeted < $0.asked } ?? [] : []
	}

	private func payment(lines: [BillPaymentLine]?) -> BillPayment {
		BillPayment(
			billId: card.billId, occurrence: card.date, showed: card.dateLeft, amount: total, date: CivilDate.text(date),
			rest: rest, lines: lines, sides: sides.all, budgetPrincipal: budgetsPrincipal
		)
	}

	private func adopt(_ shown: BillPaymentPreview) {
		let isSame = lines.count == shown.lines.count && zip(lines, shown.lines).allSatisfy { $0.value.loanAccountId == $1.loanAccountId && $0.value.part == $1.part }
		if isSame {
			take(shown.lines)
			return
		}
		lines = shown.lines.enumerated().map { index, value in
			let isTyped = shown.restLine != UInt32(index) && !(value.loanAccountId != nil && value.part == nil)
			let line = Line(id: index, value: value, field: isTyped ? field(value.amount) : nil)
			if needsStatement(line) { line.field?.type("") }
			return line
		}
		(shares, typedShares) = ([:], [:])
		for section in sections where showsShares && !section.takesRest {
			if let loan = section.loanAccountID { shares[loan] = field(section.total) }
		}
	}

	private func field(_ amount: Int64) -> AmountFieldModel {
		AmountFieldModel(amount: abs(amount), style: model.numberStyle, reader: model.reader)
	}

	/// New figures into the lines and their fields. One being typed already reads as its figure, so it isn't touched.
	private func take(_ values: [BillPaymentLine], typing: AmountFieldModel? = nil) {
		for (line, value) in zip(lines, values) {
			let changed = line.value.amount != value.amount
			line.value = value
			if changed, let field = line.field, field !== typing { field.type(text(value.amount)) }
		}
		for section in sections {
			guard let share = section.share, share !== typing else { continue }
			if share.text != text(section.total) { share.type(text(section.total)) }
		}
	}

	private func text(_ amount: Int64) -> String {
		model.reader.editText(magnitude(amount), style: model.numberStyle)
	}

	/// A figure in the payment's direction, so one that goes against it has a minus.
	private func magnitude(_ amount: Int64) -> Int64 { total < 0 ? -amount : amount }

	private func rebalance(to total: Int64, isOvertaken: () -> Bool) async -> Bool {
		guard let first = lines.first else { return true }
		let kept = BillLineChange.line(at: UInt32(first.id), amount: magnitude(first.value.amount))
		self.total = total
		return await change(kept, typing: nil, isOvertaken: isOvertaken)
	}

	/// Puts each typed figure in, one at a time, so the core moves the others.
	private func readLines(isOvertaken: () -> Bool) async -> Bool {
		for line in lines {
			guard let field = line.field, !field.text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
			guard let typed = await field.peek(), !isOvertaken() else { return false }
			guard typed != magnitude(line.value.amount) else { continue }
			line.isOurs = false
			guard await change(.line(at: UInt32(line.id), amount: typed), typing: field, isOvertaken: isOvertaken) else { return false }
			line.typed = typed
		}
		for section in sections {
			guard let loan = section.loanAccountID, let field = section.share else { continue }
			guard let typed = await field.peek(), !isOvertaken() else { return false }
			guard typed != magnitude(section.total) else { continue }
			guard await change(.share(loanAccountId: loan, amount: typed), typing: field, isOvertaken: isOvertaken) else { return false }
			typedShares[loan] = field.text
		}
		return true
	}

	private func change(_ change: BillLineChange, typing: AmountFieldModel?, isOvertaken: () -> Bool) async -> Bool {
		let values = lines.map(\.value)
		let (rest, total) = (preview?.restLine, total)
		guard let moved = try? await Core.run({ try changeBillLine(lines: values, restLine: rest, total: total, change: change) }), !isOvertaken() else { return false }
		hasOwnLines = true
		take(moved, typing: typing)
		return true
	}
}
