import Foundation
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport

/// docs/finance/migration.md MIG-1.1 and ynab-import-export.md YNAB-6.6: a YNAB import ends
/// on the upgrade page too, with its transfer pairs answered first.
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

	@Test func aYnabImportEndsOnTheUpgradePageWhenTheCoreSaysItIsDue() async {
		library.ynabOfferDue = true
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request, skippingUpgrade: false)
		#expect(workspace.onboarding?.step == .upgrade)
		#expect(!workspace.isYnabFollowUpPending)
	}

	@Test func theImportJustEndsWhenThereIsNothingToSetUp() async {
		library.ynabOfferDue = false
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request, skippingUpgrade: false)
		#expect(workspace.onboarding == nil && !workspace.upgradeOfferPending)
	}

	@Test func theTransferPairsAreAnsweredBeforeThePage() async throws {
		library.ynabOfferDue = true
		library.ynabPairs = [Self.pair]
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request, skippingUpgrade: false)
		let flow = try #require(workspace.onboarding)
		#expect(workspace.ynabPairs != nil && workspace.isYnabFollowUpPending)
		#expect(flow.step == .save && flow.isBusy && flow.upgrade == nil, "they change what's on it")
		flow.close()
		#expect(workspace.onboarding === flow)

		workspace.ynabPairs = nil
		await eventually { flow.step == .upgrade }
		#expect(flow.step == .upgrade && !flow.isBusy && !workspace.isYnabFollowUpPending)
	}

	@Test func inOnboardingThePairsShowAfterBackups() async throws {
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
		#expect(workspace.ynabPairs == nil && workspace.isYnabFollowUpPending)
		await flow.skipBackupFolder()
		#expect(workspace.ynabPairs != nil && flow.step == .backups)
		workspace.ynabPairs = nil
		await eventually { flow.step == .upgrade }
		#expect(flow.path.suffix(3) == [.save, .backups, .upgrade])
		flow.skipUpgrade()
		#expect(workspace.onboarding == nil)
		#expect(workspace.destination == .screen(.budget))
	}

	@Test func theTransferPairsShowWhenTheImportOnlySucceedsOnTryAgain() async throws {
		library.ynabPairs = [Self.pair]
		library.ynabError = .Storage(message: "disk I/O error")
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request, skippingUpgrade: false)
		#expect(workspace.alert?.offersRetry == true)
		#expect(workspace.ynabPairs == nil)
		#expect(!workspace.isYnabFollowUpPending)
		library.ynabError = nil
		await workspace.retryFailedAction()
		await workspace.saveImport(skippingUpgrade: false)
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
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request, skippingUpgrade: false)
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
		await workspace.createYnabBudget(name: "From YNAB", request: Self.request, skippingUpgrade: false)
		#expect(workspace.alert?.offersRetry == true)
		#expect(!workspace.isYnabFollowUpPending)
		#expect(!workspace.upgradeOfferPending && workspace.onboarding == nil)
		library.ynabError = nil
		await workspace.retryFailedAction()
		await workspace.saveImport(skippingUpgrade: false)
		#expect(workspace.onboarding?.step == .upgrade, "the retry ends on it as the first attempt would have")
	}
}
