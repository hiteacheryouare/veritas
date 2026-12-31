import Foundation
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport

/// docs/finance/migration.md MIG-1.1 and ynab-import-export.md YNAB-6.6: a YNAB import makes the
/// "Set goals now" offer due, and it waits for the transfer pairs sheet so two sheets never show at once.
@MainActor
struct YnabOfferTests {
	let library = OnboardingLibrary()
	let folder = TestFolder("onboarding")
	let workspace: WorkspaceModel
	let defaults: UserDefaults

	init() {
		defaults = UserDefaults(suiteName: TestDefaults.suite("veritas-ynab-offer"))!
		defaults.set(ExperienceLevel.some.rawValue, forKey: ExperienceLevel.storageKey)
		let settings = InMemoryBudgetSettings()
		try? settings.rememberBackupFolder(URL(filePath: "/backups"))
		workspace = WorkspaceModel(library: library, localSettings: settings, format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults, preferences: defaults), panels: folder.panels)
	}

	private static let pair = CsvTransferPair(
		first: CsvPairRow(transactionId: "out", accountId: "checking", accountName: "Checking", date: "2026-11-28"),
		second: CsvPairRow(transactionId: "in", accountId: "savings-account", accountName: "Savings", date: "2026-11-29"),
		amount: 10_000, message: nil, marked: false
	)

	private static var request: YnabRequest {
		YnabRequest(
			files: [], format: NumberFormat(currency: "USD", style: .commaDot, hideDecimals: false), dateOrder: nil, confirmCurrency: false,
			accountTypes: [], income: .unanswered, payment: [], hidden: [], incomeGroupName: nil, incomeCategoryName: nil, today: "2026-12-01"
		)
	}

	@Test func theOfferIsArmedAfterAYnabImportWhenTheCoreSaysItIsDue() async {
		library.ynabOfferDue = true
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request)
		#expect(workspace.upgradeOfferPending)
		#expect(!workspace.isYnabFollowUpPending)
		await workspace.presentPendingUpgrade()
		#expect(workspace.upgrade?.step == .offer)
	}

	@Test func theOfferIsNotArmedWhenNothingLooksLikeAGoal() async {
		library.ynabOfferDue = false
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request)
		#expect(!workspace.upgradeOfferPending)
	}

	@Test func theOfferWaitsForTheTransferPairsSheetToClose() async {
		library.ynabOfferDue = true
		library.ynabPairs = [Self.pair]
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request)
		#expect(workspace.ynabPairs != nil)
		#expect(workspace.upgradeOfferPending)
		#expect(workspace.isYnabFollowUpPending)
		await workspace.presentPendingUpgrade()
		#expect(workspace.upgrade == nil, "one sheet at a time")
		#expect(workspace.upgradeOfferPending, "it stays pending")

		workspace.ynabPairs = nil
		#expect(!workspace.isYnabFollowUpPending)
		await workspace.presentPendingUpgrade()
		#expect(workspace.upgrade?.step == .offer)
	}

	@Test func duringOnboardingThePairsWaitForTheBudgetScreenAndThenTheOfferWaitsForThem() async throws {
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults, preferences: defaults), panels: folder.panels)
		library.ynabOfferDue = true
		library.ynabPairs = [Self.pair]
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		flow.choose(source: .ynab)
		await flow.advance()
		await flow.advance()
		flow.reviewYnabFiles([YnabFile(name: "Budget - Register.csv", bytes: Data("stub".utf8))])
		let sheet = try #require(workspace.ynabImport)
		await sheet.load()
		sheet.choose(currency: "USD")
		await sheet.settle()
		sheet.next()
		sheet.next()
		sheet.next()
		await sheet.create()
		#expect(flow.step == .save && !workspace.isYnabFollowUpPending, "nothing is looked for in a budget that isn't saved")
		await flow.advance()

		#expect(flow.step == .backups)
		#expect(workspace.ynabPairs == nil, "not over onboarding")
		#expect(workspace.isYnabFollowUpPending)
		#expect(workspace.upgradeOfferPending)
		flow.skipBackupFolder()
		#expect(workspace.onboarding == nil)
		#expect(workspace.destination == .screen(.budget))
		#expect(workspace.ynabPairs != nil, "the pairs show on the Budget screen")
		await workspace.presentPendingUpgrade()
		#expect(workspace.upgrade == nil)
		workspace.ynabPairs = nil
		await workspace.presentPendingUpgrade()
		#expect(workspace.upgrade?.step == .offer)
	}

	@Test func theTransferPairsShowWhenTheImportOnlySucceedsOnTryAgain() async throws {
		library.ynabPairs = [Self.pair]
		library.ynabError = .Storage(message: "disk I/O error")
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request)
		#expect(workspace.alert?.offersRetry == true)
		#expect(workspace.ynabPairs == nil)
		#expect(!workspace.isYnabFollowUpPending)
		library.ynabError = nil
		await workspace.retryFailedAction()
		await workspace.saveImport()
		let model = try #require(workspace.ynabPairs, "the retry shows the sheet as the first attempt would have")
		#expect(model.pairs.count == 1)
	}

	@Test func aYnabExportOnboardingCantReadIsSaidOnTheDropArea() async throws {
		library.ynabError = .Storage(message: "disk I/O error")
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		flow.choose(source: .ynab)
		await flow.advance()
		await flow.advance()
		flow.reviewYnabFiles([YnabFile(name: "Budget - Register.csv", bytes: Data("stub".utf8))])
		let sheet = try #require(workspace.ynabImport)
		await sheet.load()
		sheet.choose(currency: "USD")
		await sheet.settle()
		sheet.next()
		sheet.next()
		sheet.next()
		await sheet.create()
		#expect(flow.readFailure != nil && flow.step == .importFile && workspace.alert == nil, "it's said where the files were dropped")
		library.ynabError = nil
		flow.reviewYnabFiles([YnabFile(name: "Budget - Register.csv", bytes: Data("stub".utf8))])
		#expect(flow.readFailure == nil && workspace.ynabImport != nil, "choosing again starts over")
	}

	@Test func aFailedYnabRetryLeavesNothingPendingAndTheWindowFree() async {
		library.ynabError = .Storage(message: "disk I/O error")
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request)
		#expect(workspace.alert?.offersRetry == true)
		await workspace.retryFailedAction()
		#expect(workspace.alert?.offersRetry == true, "Try again is offered again")
		#expect(!workspace.isYnabFollowUpPending, "the retry's opener set the flag, and its failure puts it back")
		#expect(!workspace.isImportingBudget)
		#expect(workspace.canImportYnab)
	}

	@Test func aFailedYnabCreateLeavesNothingPendingAndNoOffer() async {
		library.ynabOfferDue = true
		library.ynabError = .Storage(message: "disk I/O error")
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request)
		#expect(workspace.alert?.offersRetry == true)
		#expect(!workspace.isYnabFollowUpPending)
		#expect(!workspace.upgradeOfferPending)
		library.ynabError = nil
		await workspace.retryFailedAction()
		await workspace.saveImport()
		#expect(workspace.upgradeOfferPending, "the retry arms it as the first attempt would have")
	}
}
