import Foundation
import Observation
import VeritasCore

/// "Interest on {account}": turning interest on for a savings account, and changing it later.
@MainActor
@Observable
public final class SavingsInterestModel: Identifiable {
	public let id = UUID()
	public let accountID: String
	public let accountName: String
	/// Opened again it has the switch, and its rate has a place of its own.
	public let hasRate: Bool
	public let isOnBudget: Bool
	public var isOn: Bool
	public var rateText = ""
	public var basis = InterestBasis.apy
	public var compounds: InterestCompounds
	public var posting: InterestPosting
	public var arrives: InterestArrives
	public var lastArrived: Date
	public var categoryID: String?
	public private(set) var envelopes: [EnvelopeGroup] = []
	public private(set) var problem: String?
	public private(set) var isSaving = false
	public private(set) var canFindRate = false

	@ObservationIgnored public let workspace: WorkspaceModel
	@ObservationIgnored private let openedLastArrived: Date

	public init(workspace: WorkspaceModel, accountID: String, accountName: String, form: SavingsInterestForm, isOnBudget: Bool) {
		self.workspace = workspace
		self.accountID = accountID
		self.accountName = accountName
		self.isOnBudget = isOnBudget
		hasRate = form.hasRate
		isOn = form.hasRate ? form.interest.isOn : true
		compounds = form.interest.compounds
		posting = form.interest.posting
		arrives = form.interest.arrives
		categoryID = form.interest.categoryId
		let last = form.interest.lastArrived.flatMap { CivilDate.date($0) } ?? AppClock.shared.now
		lastArrived = last
		openedLastArrived = last
	}

	/// A rate found from two balances, still to be saved.
	public func fill(_ rate: FoundInterestRate) {
		rateText = interestRateText(rateE8: rate.rateE8, style: workspace.numberStyle)
		basis = rate.basis
	}

	public var words: InterestWords { InterestWords(workspace) }
	public var latest: Date { CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now }

	public func load() async {
		let id = accountID, today = WorkspaceModel.today()
		if isOnBudget {
			let month = Month(date: today) ?? Month(year: 2026, month: 1)
			envelopes = await workspace.budgetMonth(month)?.groups.filter { $0.isIncome && !$0.hidden } ?? []
		}
		if !hasRate { canFindRate = await workspace.report { try await $0.canFindInterestRate(id, today: today) } ?? false }
	}

	/// The APY a typed interest rate makes.
	public var apyCaption: String? {
		guard basis == .interestRate, case .rate(let rateE8) = readInterestRate(text: rateText),
			let apy = try? interestRateApy(rateE8: rateE8, compounds: compounds, arrives: arrives) else { return nil }
		return words.aboutApy(apy)
	}

	/// On budget, interest needs an income envelope to go to.
	public var needsEnvelope: Bool { isOn && isOnBudget && categoryID == nil }

	public func save() async -> Bool {
		guard !isSaving, !needsEnvelope else { return false }
		var rate: InterestRateDraft?
		if !hasRate {
			let read = readInterestRate(text: rateText)
			guard case .rate(let rateE8) = read else {
				problem = InterestWords.problem(read, typed: rateText, isLoan: false)
				return false
			}
			rate = InterestRateDraft(from: nil, rateE8: rateE8, basis: basis)
		}
		problem = nil
		isSaving = true
		defer { isSaving = false }
		let interest = SavingsInterest(
			isOn: isOn, posting: posting, arrives: arrives, compounds: compounds,
			lastArrived: lastArrived == openedLastArrived && hasRate ? nil : CivilDate.text(lastArrived),
			categoryId: isOnBudget ? categoryID : nil, rate: rate
		)
		return await workspace.perform(.interest(command: .saveSavings(accountId: accountID, interest: interest), today: WorkspaceModel.today()), inline: { problem = $0 })
	}
}

/// The rate a new savings account can start with. It can stay empty.
@MainActor
@Observable
public final class NewSavingsRateModel {
	public var rateText = ""
	public var basis = InterestBasis.apy
	public private(set) var problem: String?

	@ObservationIgnored private let workspace: WorkspaceModel

	public init(workspace: WorkspaceModel) {
		self.workspace = workspace
	}

	public var isEmpty: Bool { rateText.trimmingCharacters(in: .whitespaces).isEmpty }

	/// The APY a typed interest rate makes on what the core assumes of a new account.
	public var apyCaption: String? {
		guard basis == .interestRate, case .rate(let rateE8) = readInterestRate(text: rateText),
			let apy = try? interestRateApy(rateE8: rateE8, compounds: .everyDay, arrives: .everyMonth) else { return nil }
		return InterestWords(workspace).aboutApy(apy)
	}

	/// The typed rate, or `nil` with `problem` set when it can't be read.
	public func draft() -> InterestRateDraft? {
		let read = readInterestRate(text: rateText)
		problem = InterestWords.problem(read, typed: rateText, isLoan: false)
		guard case .rate(let rateE8) = read else { return nil }
		return InterestRateDraft(from: nil, rateE8: rateE8, basis: basis)
	}
}

/// Loan details: its rate, whether it's being paid, and what we assumed about its interest.
@MainActor
@Observable
public final class LoanDetailsModel: Identifiable {
	/// Why the sheet opened, which chooses what it opens on.
	public enum Opening: Equatable, Sendable {
		case asIs
		case notPaying
		case payingAgain(date: String)
	}

	public enum Charging: Hashable, CaseIterable, Sendable { case notYet, from, asAdded }

	public let id = UUID()
	public let accountID: String
	public let accountName: String
	public private(set) var form: LoanDetailsForm?
	public var rateText = "" {
		didSet { if rateText != oldValue { question.typedAnother() } }
	}
	public var isPaying = true {
		didSet {
			guard isPaying != oldValue else { return }
			switchesBill = true
			settleCheck()
		}
	}
	public var firstPayment: Date
	public let payment: AmountFieldModel
	public var isBuilding = true {
		didSet { settleCheck() }
	}
	/// `nil` is "Not sure yet".
	public var startsAgain: Date? {
		didSet { settleCheck() }
	}
	public var switchesBill = true
	/// The balance it was added with has its unpaid interest in it (INT-4.1g).
	public var includesInterest = false
	public var checkMonths: UInt8? {
		didSet { checkBefore = nil }
	}
	public var method = LoanInterestMethod.daily
	public var lastPayment: Date?
	public var firstDue: Date?
	public let unpaid: AmountFieldModel
	public var paymentDay: UInt8?
	public var lender = ""
	public var notPayingSince: Date
	public var charging = Charging.notYet
	public var chargedFrom: Date
	public private(set) var preview: LoanDetailsPreview?
	/// What the balance says about the unpaid figure, as last read.
	public private(set) var inBalance: LoanUnpaidInBalance?
	/// How much more unpaid interest the balance has than the figure typed, once they've stopped typing it.
	public private(set) var unpaidLower: Int64?
	/// The same the other way: how much of it the loan hasn't got, because its entry has another amount that we leave alone.
	public private(set) var unpaidShort: LoanUnpaidShort?
	/// It can't be both lower and higher than what the loan has.
	public var unpaidWarning: String? { unpaidLower.map(words.unpaidLower) ?? unpaidShort.map(words.unpaidShort) }
	/// A rate above 100%, once they have tried to save it.
	public var rateWarning: String? { showsRate ? question.asked.map(words.aboveAHundred) : nil }
	private var question = LoanRateQuestion()
	/// What saving does to interest already on the loan, waiting for a yes.
	public var review: InterestReview?
	/// Why what's on screen now can't be saved, such as a change that would take out a cleared row.
	public private(set) var refusal: String?
	/// The same, when it's the last payment they chose that can't be saved.
	public var lastPaymentProblem: String? { isLastPaymentRefused ? refusal : nil }
	private var isLastPaymentRefused = false
	public private(set) var problem: String?
	public private(set) var isSaving = false
	public private(set) var canFindRate = false

	@ObservationIgnored public let workspace: WorkspaceModel
	@ObservationIgnored private let opening: Opening
	@ObservationIgnored private var openedPaying = true
	@ObservationIgnored private var openedBuilding = true
	/// How often the rate was checked before a 0% stretch changed it, until the person chooses.
	@ObservationIgnored private var checkBefore: UInt8??
	@ObservationIgnored private let newestRead: NewestRead
	@ObservationIgnored private var openedKey: [AnyHashable] = []
	/// The unpaid figure they stopped at, and the one the preview read.
	@ObservationIgnored private var settledUnpaid = ""
	@ObservationIgnored private var previewedUnpaid = ""
	/// The budget the preview was read from, as `changeCount`.
	@ObservationIgnored private var previewedAt = 0

	public init(workspace: WorkspaceModel, accountID: String, accountName: String, opening: Opening = .asIs, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		newestRead = NewestRead(workspace)
		self.accountID = accountID
		self.accountName = accountName
		self.opening = opening
		let now = CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
		(firstPayment, notPayingSince, chargedFrom) = (now, now, now)
		payment = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: reader)
		payment.type("")
		unpaid = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: reader)
		self.reader = reader
	}

	@ObservationIgnored private let reader: any AmountReader

	public var words: InterestWords { InterestWords(workspace) }
	public var latest: Date { CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now }
	/// The loan's own way of counting, and by the month. A student loan's year is its own.
	public var methods: [LoanInterestMethod] { [form?.details.method == .monthly ? .daily : form?.details.method ?? .daily, .monthly] }
	public var nextMonth: Date {
		(Month(date: WorkspaceModel.today())?.adding(months: 1).firstDay).flatMap { CivilDate.date($0) } ?? latest
	}

	/// It wasn't being paid until now.
	public var isStartingToPay: Bool { form != nil && isPaying && !openedPaying }
	/// A monthly loan with no payment yet.
	public var asksFirstDue: Bool { isPaying && form?.hasPayment == false && lastPayment == nil && method == .monthly }
	public var firstDueShown: Date { firstDue ?? latest }
	/// A rate it has is changed on the page, which asks from when. Here it's only the first one, or the one a 0% stretch leaves or goes back to.
	public var showsRate: Bool {
		guard let form else { return false }
		return form.details.rateE8 == nil || !openedBuilding || !(isPaying || isBuilding)
	}
	/// What's unpaid is already in the balance, so there's none to say.
	public var asksUnpaid: Bool { !includesInterest || form?.hasPayment == true }
	public var showsBill: Bool {
		guard let bill = form?.bill else { return false }
		return isPaying ? isStartingToPay && bill.isPaused : !bill.isPaused && openedPaying
	}

	public func load() async {
		guard form == nil else { return }
		let id = accountID, today = WorkspaceModel.today()
		guard let found = await workspace.report({ try await $0.loanDetails(id, today: today) }) else { return }
		open(found)
		if opening == .asIs { openedKey = key }
		canFindRate = await workspace.report { try await $0.canFindInterestRate(id, today: today) } ?? false
		await refreshPreview()
	}

	private func open(_ found: LoanDetailsForm) {
		let details = found.details, style = workspace.numberStyle
		question.known = details.rateE8
		rateText = details.rateE8.map { interestRateText(rateE8: $0, style: style) } ?? ""
		if let amount = details.payment { payment.type(reader.editText(amount, style: style)) }
		if let amount = details.unpaid { unpaid.type(reader.editText(amount, style: style)) }
		paymentDay = details.paymentDay
		lender = details.lender ?? ""
		method = details.method
		checkMonths = details.checkMonths
		lastPayment = details.lastPayment.flatMap { CivilDate.date($0) }
		firstDue = details.firstDue.flatMap { CivilDate.date($0) }
		includesInterest = details.balanceIncludesInterest
		notPayingSince = CivilDate.date(found.since) ?? notPayingSince
		if case .no(let since, let building, let again, let charged) = details.paying {
			(openedPaying, openedBuilding) = (false, building)
			isPaying = false
			isBuilding = building
			startsAgain = again.flatMap { CivilDate.date($0) }
			notPayingSince = CivilDate.date(since) ?? notPayingSince
			switch charged {
			case .notYet: charging = .notYet
			case .asAdded: charging = .asAdded
			case .from(let date):
				charging = .from
				chargedFrom = CivilDate.date(date) ?? chargedFrom
			}
			checkMonths = details.checkMonths
		}
		inBalance = found.inBalance
		settledUnpaid = unpaid.text
		form = found
		switch opening {
		case .asIs: break
		case .notPaying: isPaying = false
		case .payingAgain(let date):
			firstPayment = CivilDate.date(date) ?? firstPayment
			isPaying = true
		}
	}

	/// A 0% stretch with no end in sight is checked at least twice a year (INT-4.10).
	private func settleCheck() {
		guard form != nil else { return }
		if !isPaying, !isBuilding, startsAgain == nil {
			guard checkMonths.map({ $0 > 6 }) ?? true else { return }
			let before = checkMonths
			checkMonths = 6
			checkBefore = .some(before)
		} else if let before = checkBefore {
			checkMonths = before
		}
	}

	/// The view reads what saving would do whenever this changes.
	public var key: [AnyHashable] {
		[
			form == nil, rateText, isPaying, firstPayment, payment.text, isBuilding, startsAgain, includesInterest, checkMonths, method, lastPayment, firstDue,
			unpaid.text, paymentDay, notPayingSince, charging, chargedFrom
		]
	}

	/// Returns once the newest read has its answer, which may be one that began after this and took its place.
	public func refreshPreview() async {
		await newestRead { await self.read(isOvertaken: $0) }
	}

	private func read(isOvertaken: () -> Bool) async {
		let typed = unpaid.text, change = workspace.changeCount
		guard let details = await details(reporting: false) else {
			guard !isOvertaken() else { return }
			preview = nil
			refuse(nil)
			return
		}
		let id = accountID, today = WorkspaceModel.today()
		let found = await workspace.attempt { try await $0.loanDetailsPreview(id, details: details, today: today) }
		guard !isOvertaken() else { return }
		preview = if case .success(let shown)? = found { shown } else { nil }
		previewedAt = change
		inBalance = preview?.inBalance ?? inBalance
		previewedUnpaid = typed
		compareUnpaid()
		let isUntouched = key == openedKey || (showsRate && rateText.trimmingCharacters(in: .whitespaces).isEmpty)
		if case .failure(let error)? = found, !isUntouched, case .inline(let message) = ErrorPresentation(error) {
			let isLastPayment = await isFromLastPayment(message, in: details)
			guard !isOvertaken() else { return }
			refuse(message, isLastPayment: isLastPayment)
		} else {
			refuse(nil)
		}
	}

	/// The core gives a reason and not the field it's about, so we ask again with the last payment it opened with.
	private func isFromLastPayment(_ reason: String, in details: LoanDetails) async -> Bool {
		guard let opened = form?.details, details.lastPayment != opened.lastPayment else { return false }
		var before = details
		(before.lastPayment, before.firstDue) = (opened.lastPayment, opened.firstDue)
		let id = accountID, today = WorkspaceModel.today()
		switch await workspace.attempt({ [before] in try await $0.loanDetailsPreview(id, details: before, today: today) }) {
		case .success?: return true
		case .failure(let error)?:
			guard case .inline(let other) = ErrorPresentation(error) else { return false }
			return other != reason
		case nil: return false
		}
	}

	/// They stopped typing the unpaid figure, so it can be compared: every figure starts out too low.
	public func settleUnpaid() async {
		settledUnpaid = unpaid.text
		if previewedUnpaid == settledUnpaid { compareUnpaid() } else { await refreshPreview() }
	}

	private func compareUnpaid() {
		guard unpaid.text == settledUnpaid, previewedUnpaid == settledUnpaid else { return }
		unpaidLower = isPaying ? preview?.inBalance.more : nil
		unpaidShort = isPaying ? preview?.inBalance.short : nil
	}

	/// Saving says the same thing, so that goes with the change that caused it.
	private func refuse(_ reason: String?, isLastPayment: Bool = false) {
		if problem == refusal { problem = nil }
		refusal = reason
		isLastPaymentRefused = isLastPayment
	}

	/// Saving opens the list of what changes, which says all of it.
	public var hasChanges: Bool { preview?.changes != nil }

	/// What the line under the card says saving does, while no list of changes says it.
	private var said: Said? {
		guard let preview, !hasChanges, preview.adds != nil || !preview.payments.isEmpty else { return nil }
		return Said(adds: preview.adds, payments: preview.payments)
	}

	public var linesToRead: LinesToRead { LinesToRead(warnings: ["rate": rateWarning, "unpaid": unpaidWarning], notes: ["said": said.map { .init($0, says: note ?? "") }]) }

	private struct Said: Hashable {
		let adds: LoanInterestToAdd?
		let payments: [InterestPayment]
	}

	/// The one line under the card.
	public var note: String? {
		var lines: [String?] = []
		if isStartingToPay { lines.append(preview?.addsThrough.flatMap { $0 == preview?.adds?.last ? nil : words.addsThrough($0) }) }
		if let preview, !hasChanges { lines += [words.unsplit(preview.payments, withYear: false, saving: true), preview.adds.map(words.savingAdds)] }
		if !isPaying, isBuilding { lines.append(InterestWords.addsInterest(method)) }
		let shown = lines.compactMap(\.self)
		return shown.isEmpty ? nil : shown.joined(separator: " ")
	}

	private func details(reporting: Bool) async -> LoanDetails? {
		guard let form else { return nil }
		var details = form.details
		let typed = rateText.trimmingCharacters(in: .whitespaces)
		if !showsRate {
			details.rateE8 = form.details.rateE8
		} else if typed.isEmpty {
			details.rateE8 = nil
		} else {
			let read = readLoanRate(text: typed)
			guard case .rate(let rateE8) = read else {
				if reporting { problem = InterestWords.problem(read, typed: typed, isLoan: true) }
				return nil
			}
			details.rateE8 = rateE8
		}
		for (field, path) in [(payment, \LoanDetails.payment), (unpaid, \LoanDetails.unpaid)] {
			if field.text.trimmingCharacters(in: .whitespaces).isEmpty || (path == \LoanDetails.unpaid && !asksUnpaid) {
				details[keyPath: path] = nil
				continue
			}
			guard let amount = reporting ? await field.commit() : await field.peek() else {
				if reporting { problem = field.problem }
				return nil
			}
			details[keyPath: path] = path == \LoanDetails.unpaid && amount == 0 && form.details.unpaid == nil ? nil : amount
		}
		if isPaying {
			details.paying = .yes(firstPayment: isStartingToPay ? CivilDate.text(firstPayment) : nil)
		} else {
			let charged: LoanChargedOnAdded = switch charging {
			case .notYet: .notYet
			case .asAdded: .asAdded
			case .from: .from(date: CivilDate.text(chargedFrom))
			}
			details.paying = .no(
				since: CivilDate.text(notPayingSince), isBuilding: isBuilding,
				startsAgain: isBuilding ? nil : startsAgain.map { CivilDate.text($0) }, chargedOnAdded: charged
			)
		}
		details.balanceIncludesInterest = includesInterest
		details.paymentDay = paymentDay
		let name = lender.trimmingCharacters(in: .whitespaces)
		details.lender = name.isEmpty ? nil : name
		details.method = method
		details.checkMonths = checkMonths
		details.lastPayment = lastPayment.map { CivilDate.text($0) }
		details.firstDue = asksFirstDue ? CivilDate.text(firstDueShown) : nil
		details.bill = showsBill && switchesBill ? (isPaying ? .resume : .pause) : .leave
		return details
	}

	private func askAboutRate() {
		guard showsRate, case .rate(let rateE8) = readLoanRate(text: rateText) else { return }
		question.ask(about: rateE8)
	}

	/// `false` keeps the sheet open: it couldn't be saved, a warning or the line under the card is new, or `review` has what to read first.
	/// `read` is what was on screen when they pressed Save, because a line can come up before this starts.
	public func save(having read: LinesToRead) async -> Bool {
		guard !isSaving else { return false }
		isSaving = true
		defer { isSaving = false }
		problem = nil
		let shownAt = previewedAt
		let checked = await workspace.checked({ await details(reporting: true) }) {
			settledUnpaid = unpaid.text
			await refreshPreview()
			askAboutRate()
		}
		guard let details = checked else { return false }
		guard !linesToRead.hasNew(since: read) else {
			if previewedAt != shownAt { problem = InterestWords.movedOn }
			return false
		}
		let command = InterestCommand.saveLoanDetails(accountId: accountID, details: details)
		switch await workspace.start(command, as: .save, on: accountName, previewed: preview.map { .loanDetails(preview: $0) }, inline: { problem = $0 }) {
		case .saved: return true
		case .refused:
			if preview != nil { await refreshPreview() }
			return false
		case .asks(let changes):
			review = changes
			return false
		case .adds: return false
		}
	}
}

/// "Find the rate": a balance now, another later, and the rate that fits both (INT-8).
@MainActor
@Observable
public final class FindRateModel: Identifiable {
	public enum Step: Equatable, Sendable {
		case first
		case second
		case answer(InterestAnswer)
	}

	public let id = UUID()
	public let accountID: String
	public let accountName: String
	public let isLoan: Bool
	public let before: InterestBalance?
	public private(set) var step: Step
	public let balance: AmountFieldModel
	public var on: Date
	public var askOn: Date
	/// It holds everything it opens with.
	public private(set) var isReady: Bool
	public let interest: AmountFieldModel
	/// Which of a loan's two rates is chosen.
	public var picksSecond = false
	/// What using the rate adds, when that is all it does to the interest there.
	public private(set) var adds: LoanInterestToAdd?
	public private(set) var problem: String?
	public private(set) var isWorking = false
	/// It remembers every rate asked about while this is open, so going back to one doesn't ask again.
	private var question: LoanRateQuestion
	/// What a loan's new rate does to interest already on it, waiting for a yes.
	public var review: InterestReview?
	/// The savings sheet has to choose an envelope before a rate can be used.
	public let needsEnvelope: Bool

	@ObservationIgnored public let workspace: WorkspaceModel
	@ObservationIgnored private let reader: any AmountReader
	/// What we last filled the interest in with.
	@ObservationIgnored private var filledInterest = ""
	@ObservationIgnored private var filledAskOn: Date
	@ObservationIgnored private var reads = 0

	public init(workspace: WorkspaceModel, accountID: String, accountName: String, isLoan: Bool, balance now: Int64, finding: InterestFinding?, known: Int64? = nil, needsEnvelope: Bool = false, reader: any AmountReader = CoreAmountReader()) {
		self.workspace = workspace
		self.accountID = accountID
		self.accountName = accountName
		self.isLoan = isLoan
		self.needsEnvelope = needsEnvelope
		self.reader = reader
		question = LoanRateQuestion(known: known)
		before = finding?.last
		step = finding == nil ? .first : .second
		balance = AmountFieldModel(amount: now, style: workspace.numberStyle, reader: reader)
		if finding != nil { balance.type("") }
		interest = AmountFieldModel(amount: 0, style: workspace.numberStyle, reader: reader)
		interest.type("")
		let today = CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now
		on = today
		askOn = today
		filledAskOn = today
		isReady = finding != nil
	}

	public var words: InterestWords { InterestWords(workspace) }
	public var latest: Date { CivilDate.date(WorkspaceModel.today()) ?? AppClock.shared.now }
	public var earliest: Date? { before.flatMap { CivilDate.date($0.on) }.flatMap { Calendar.current.civil.date(byAdding: .day, value: 1, to: $0) } }
	public var firstAsk: Date { Calendar.current.civil.date(byAdding: .day, value: 1, to: latest) ?? latest }

	/// The day to ask again follows the balance's own date until it is changed.
	public func loadAskDate() async {
		let id = accountID, from = CivilDate.text(on), today = WorkspaceModel.today()
		let found = await workspace.report { try await $0.interestAskDate(id, from: from, today: today) }
		guard !Task.isCancelled else { return }
		isReady = true
		guard askOn == filledAskOn, let date = found.flatMap({ CivilDate.date($0) }) else { return }
		askOn = max(date, firstAsk)
		filledAskOn = askOn
	}

	/// The person typed the interest, so what the balances say no longer fills it in.
	private var ownInterest: Bool { !interest.text.trimmingCharacters(in: .whitespaces).isEmpty && interest.text != filledInterest }

	/// Fills in what the register doesn't explain, as the balance is typed.
	public func fillInterest() async {
		guard step == .second, !ownInterest else { return }
		reads += 1
		let mine = reads
		guard let now = await balance.peek(), now != 0 || !balance.text.isEmpty else { return }
		let reading = InterestReading(balance: InterestBalance(balance: now, on: CivilDate.text(on)), interest: nil)
		let id = accountID, today = WorkspaceModel.today()
		let found = await workspace.attempt { try await $0.findInterestRate(id, reading: reading, today: today) }
		guard mine == reads, !ownInterest, !Task.isCancelled, case .success(let answer)? = found else { return }
		filledInterest = answer.interest.map { reader.editText($0, style: workspace.numberStyle) } ?? ""
		interest.type(filledInterest)
	}

	public func start() async -> Bool {
		guard let amount = await balance.commit() else {
			problem = balance.problem
			return false
		}
		let first = InterestBalance(balance: amount, on: CivilDate.text(on))
		return await perform(.startFinding(accountId: accountID, balance: first, askOn: CivilDate.text(askOn)))
	}

	private func reading() async -> InterestReading? {
		guard let amount = await balance.commit() else {
			problem = balance.problem
			return nil
		}
		var paid: Int64?
		if ownInterest {
			guard let typed = await interest.commit() else {
				problem = interest.problem
				return nil
			}
			paid = typed
		}
		return InterestReading(balance: InterestBalance(balance: amount, on: CivilDate.text(on)), interest: paid)
	}

	public func workOut() async {
		guard !isWorking, let reading = await reading() else { return }
		isWorking = true
		defer { isWorking = false }
		problem = nil
		let id = accountID, today = WorkspaceModel.today()
		switch await workspace.attempt({ try await $0.findInterestRate(id, reading: reading, today: today) }) {
		case .success(let answer)?:
			picksSecond = false
			adds = nil
			step = .answer(answer)
			await refreshAdds()
		case .failure(let error)?:
			if case .inline(let message) = ErrorPresentation(error) { problem = message } else { workspace.present(error) }
		case nil:
			break
		}
	}

	public func changeTheNumbers() {
		problem = nil
		step = .second
	}

	/// The rate "Use {rate}%" would use.
	public var found: FoundInterestRate? {
		guard case .answer(let answer) = step else { return nil }
		return switch answer {
		case .rate(_, let rate), .newer(_, let rate): rate
		case .either(_, let first, let second): picksSecond ? second : first
		case .lessThanRecorded, .noInterest, .notYet, .overAHundred: nil
		}
	}

	/// A loan's rate above 100%, once they have tried to use it.
	public var rateWarning: String? { found.flatMap { question.hasAsked(about: $0.rateE8) ? words.foundAboveAHundred($0.rateE8) : nil } }

	/// Without an envelope the rate goes to the savings sheet, which saves it.
	public func refreshAdds() async {
		guard let rate = found, !needsEnvelope else {
			adds = nil
			return
		}
		let read = await workspace.onlyAdds(.useFoundRate(accountId: accountID, rate: rate))
		if found == rate { adds = read }
	}

	public var linesToRead: LinesToRead { LinesToRead(warnings: ["rate": rateWarning], notes: [
		"rate": found.map { .init($0, says: words.spokenRate($0.rateE8, $0.basis)) }, "adds": adds.map { .init($0, says: words.usingRateAdds($0)) }
	]) }

	public func use(having read: LinesToRead) async -> Bool {
		guard let found, !isWorking else { return false }
		isWorking = true
		defer { isWorking = false }
		problem = nil
		if isLoan { question.ask(about: found.rateE8) }
		guard !linesToRead.hasNew(since: read) else { return false }
		switch await workspace.start(.useFoundRate(accountId: accountID, rate: found), as: .useRate(found.rateE8), on: accountName, saying: adds, inline: { problem = $0 }) {
		case .saved: return true
		case .adds(let now):
			adds = now
			return false
		case .refused: return false
		case .asks(let changes):
			review = changes
			return false
		}
	}

	public func waitForNext() async -> Bool {
		guard let reading = await reading() else { return false }
		let id = accountID, today = WorkspaceModel.today()
		guard let ask = await workspace.report({ try await $0.interestAskDate(id, from: reading.balance.on, today: today) }) else { return false }
		return await perform(.waitForNext(accountId: id, reading: reading, askOn: max(ask, CivilDate.text(firstAsk))))
	}

	private func perform(_ command: InterestCommand) async -> Bool {
		guard !isWorking else { return false }
		isWorking = true
		defer { isWorking = false }
		problem = nil
		return await workspace.perform(.interest(command: command, today: WorkspaceModel.today()), inline: { problem = $0 })
	}
}

public extension InterestAnswer {
	/// What the interest field shows.
	var interest: Int64? {
		switch self {
		case .rate(let interest, _), .either(let interest, _, _), .newer(let interest, _): interest
		case .lessThanRecorded, .noInterest, .notYet, .overAHundred: nil
		}
	}
}
