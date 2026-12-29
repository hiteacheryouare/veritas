import Foundation
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport

/// The coach marks that follow onboarding: To Budget, the month stepper, More.
@MainActor
struct GuidedTourTests {
	static let everything = TourBudget(hasToBudget: true, hasMonths: true, hasMore: true)

	private func scratchDefaults() -> (UserDefaults, String) {
		let suite = TestDefaults.suite("veritas-tour-tests")
		return (UserDefaults(suiteName: suite)!, suite)
	}

	@Test func walksThreeMarksOnTheBudgetScreen() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		#expect(tour.offer(Self.everything))

		var seen: [(TourStep?, Destination?)] = []
		while let step = tour.current {
			seen.append((step, tour.destination))
			tour.next()
		}
		#expect(seen.map(\.0) == [.toBudget, .month, .more])
		#expect(seen.map(\.1) == [.screen(.budget), .screen(.budget), .screen(.budget)])
	}

	@Test func backReturnsAStepAndStopsAtTheFirst() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		tour.offer(Self.everything)
		#expect(!tour.canGoBack)
		tour.back()
		#expect(tour.current == .toBudget)
		tour.next()
		tour.next()
		#expect(tour.current == .more)
		#expect(tour.number == 3)
		tour.back()
		#expect(tour.current == .month)
		#expect(tour.canGoBack)
	}

	@Test func finishingOnTheLastStepEndsItForGood() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		tour.offer(Self.everything)
		for _ in 0 ..< 2 { tour.next() }
		#expect(tour.isLastStep)
		#expect(TourWords.next(isLastStep: tour.isLastStep) == "Done")
		tour.next()
		#expect(tour.current == nil)
		#expect(defaults.bool(forKey: GuidedTour.finishedKey))
		#expect(!tour.offer(Self.everything), "the next budget to open doesn't start it again")
	}

	@Test func skippingEndsItForGoodInEveryWindow() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		tour.offer(Self.everything)
		tour.next()
		tour.skip()
		#expect(tour.current == nil)
		#expect(tour.isFinished)
		let otherWindow = GuidedTour(defaults: defaults)
		#expect(!otherWindow.offer(Self.everything))
		#expect(otherWindow.current == nil)
	}

	@Test func showTheTourAgainReplaysItFromTheStartAfterItWasSkipped() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		tour.offer(Self.everything)
		tour.skip()
		#expect(tour.replay(Self.everything))
		#expect(tour.current == .toBudget)
		#expect(tour.number == 1)
		tour.next()
		tour.next()
		#expect(tour.replay(Self.everything), "replaying mid-tour starts over")
		#expect(tour.current == .toBudget)
	}

	@Test func resettingHintsBringsTheTourBack() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		tour.offer(Self.everything)
		tour.skip()
		#expect(!tour.offer(Self.everything))
		FirstTimeHints(defaults: defaults).resetAll()
		#expect(tour.offer(Self.everything))
		#expect(tour.current == .toBudget)
	}

	@Test func aBudgetOpeningWhileTheTourRunsDoesNotRestartIt() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		tour.offer(Self.everything)
		tour.next()
		#expect(!tour.offer(Self.everything))
		#expect(tour.current == .month)
	}

	@Test func closingTheBudgetStopsItWithoutFinishing() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		tour.offer(Self.everything)
		tour.stop()
		#expect(tour.current == nil)
		#expect(!tour.isFinished)
		#expect(tour.offer(Self.everything), "it is offered again when a budget next opens")
	}

	@Test func stepsWithNothingToPointAtAreLeftOut() {
		let tracking = TourBudget(hasToBudget: false, hasMonths: true, hasMore: false)
		#expect(GuidedTour.steps(for: tracking) == [.month])
		let readOnly = TourBudget(hasToBudget: true, hasMonths: true, hasMore: false)
		#expect(GuidedTour.steps(for: readOnly) == [.toBudget, .month])
		let nothing = TourBudget(hasToBudget: false, hasMonths: false, hasMore: false)
		#expect(GuidedTour.steps(for: nothing).isEmpty)
	}

	@Test func aShortTourCountsOnlyItsOwnSteps() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		#expect(tour.offer(TourBudget(hasToBudget: true, hasMonths: true, hasMore: false)))
		#expect(TourWords.position(tour.number ?? 0, of: tour.steps.count) == "1 of 2")
	}

	@Test func aBudgetWithNothingToPointAtShowsNoTourAndKeepsItForLater() {
		let (defaults, suite) = scratchDefaults()
		defer { defaults.removePersistentDomain(forName: suite) }
		let tour = GuidedTour(defaults: defaults)
		#expect(!tour.offer(TourBudget(hasToBudget: false, hasMonths: false, hasMore: false)))
		#expect(tour.current == nil)
		#expect(!tour.isFinished)
	}

	@Test func readsWhatTheOpenBudgetHas() async {
		let full = WorkspaceModel(library: TourFakeLibrary(session: TourFakeSession()), format: MoneyFormat())
		await full.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(await full.tourBudget() == TourBudget(hasToBudget: true, hasMonths: true, hasMore: true))

		let tracking = WorkspaceModel(library: TourFakeLibrary(session: TourFakeSession(readOnly: .trackingBudget)), format: MoneyFormat())
		await tracking.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(await tracking.tourBudget() == TourBudget(hasToBudget: false, hasMonths: true, hasMore: false))

		let newerActual = WorkspaceModel(library: TourFakeLibrary(session: TourFakeSession(readOnly: .newerActualVersion)), format: MoneyFormat())
		await newerActual.reopen(document: URL(filePath: "/tmp/budget"))
		#expect(GuidedTour.steps(for: await newerActual.tourBudget()) == [.toBudget, .month])
	}

	@Test func everyStepSaysSomethingShortWithItsPosition() {
		for step in TourStep.allCases {
			let text = TourWords.text(step)
			let sentences = text.split(separator: ". ").count
			#expect((1 ... 3).contains(sentences), "\(step): \(text)")
			#expect(TourWords.spoken(step, number: 2, of: 3) == "Tour, step 2 of 3. \(text)")
		}
	}

	@Test func theMarksNameTheThreeThingsOnTheBudgetScreen() {
		#expect(TourWords.text(.toBudget) == "To Budget is money that's come into your budget but isn't in an envelope yet. Once you've assigned all of it, the card reads All assigned. If it goes below zero, the card says Overbudgeted until you move budget from an envelope to cover it.")
		#expect(TourWords.text(.month) == "The arrows step from one month to the next, and the dot marks this month.")
		#expect(TourWords.text(.more).hasPrefix("Move budget"))
	}
}

/// A budget whose envelopes, accounts and kind each test picks.
final class TourFakeSession: BudgetSession, @unchecked Sendable {
	let hasEnvelopes: Bool
	let hasAccounts: Bool
	let readOnly: ReadOnlyKind?
	let canExport = false

	init(hasEnvelopes: Bool = true, hasAccounts: Bool = true, readOnly: ReadOnlyKind? = nil) {
		self.hasEnvelopes = hasEnvelopes
		self.hasAccounts = hasAccounts
		self.readOnly = readOnly
	}

	func overview() async throws -> BudgetOverview {
		let accounts = [
			SidebarAccount(id: "old", name: "Old card", balance: 0, isInactive: true),
			SidebarAccount(id: "checking", name: "Checking", balance: 0)
		]
		return BudgetOverview(
			name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: readOnly,
			accountGroups: hasAccounts ? [SidebarGroup(name: "Cash", accounts: accounts)] : []
		)
	}

	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth {
		let groceries = EnvelopeRow(id: "groceries", name: "Groceries", hidden: false, budgeted: 0, spent: 0, available: 0, carryover: false, tone: .neutral, fill: 0, note: nil)
		let salary = EnvelopeRow(id: "salary", name: "Salary", hidden: false, budgeted: 0, spent: 0, available: 0, carryover: false, tone: .income, fill: 0, note: nil)
		var groups = [EnvelopeGroup(id: "income", name: "Income", isIncome: true, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [salary])]
		if hasEnvelopes {
			groups.insert(EnvelopeGroup(id: "everyday", name: "Everyday", isIncome: false, hidden: false, budgeted: 0, spent: 0, available: 0, envelopes: [groceries]), at: 0)
		}
		return BudgetMonth(
			month: month, firstMonth: month, lastMonth: month,
			toBudget: 0, toBudgetTone: .neutral, income: 0, fromLastMonth: 0, overspentLastMonth: 0, budgeted: 0, forNextMonth: 0, spent: 0, available: 0,
			groups: groups, oldScaleNotice: nil
		)
	}

	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
}

final class TourFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: TourFakeSession

	init(session: TourFakeSession) {
		self.session = session
	}

	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
