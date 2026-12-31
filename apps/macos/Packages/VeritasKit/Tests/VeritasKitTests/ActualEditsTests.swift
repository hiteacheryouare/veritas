import Foundation
import Testing
import VeritasCore
import VeritasTestSupport
@testable import VeritasKit

/// docs/finance/import-export.md EXP-6: the summary after importing a file that was edited in Actual.
@MainActor
struct ActualEditsTests {
	private let library = OnboardingLibrary()
	private let folder = TestFolder("edits")
	private let defaults = UserDefaults(suiteName: TestDefaults.suite("veritas-actual-edits"))!
	private let zip = URL(filePath: "/tmp/household.zip")

	private func makeWorkspace(asksExperience: Bool = false) -> WorkspaceModel {
		if !asksExperience { defaults.set(ExperienceLevel.some.rawValue, forKey: ExperienceLevel.storageKey) }
		return WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults, preferences: defaults), panels: folder.panels)
	}

	@Test(arguments: [
		(ActualEdit.targetChanged(goal: "Trip", from: 500_000, to: 612_345), "The target of Trip changed from $5,000.00 to $6,123.45 to match its #goal line."),
		(.goalReopened(goal: "Trip"), "We reopened Trip, because its envelope is visible again in Actual."),
		(.goalStaysClosed(goal: "Trip", kind: .savings), "Trip stays closed, because its envelope is now a savings envelope."),
		(.goalStaysClosed(goal: "Trip", kind: .debtPrincipal), "Trip stays closed, because its envelope is now a debt paydown envelope."),
		(.goalStaysClosed(goal: "Trip", kind: .income), "Trip stays closed, because its envelope is now an income envelope."),
		(.goalLineUnreadable(goal: "Trip", target: 30_000), "We can't read the #goal line on Trip, so its target stays $300.00."),
		(.severalGoalLines(goal: "Trip", target: 30_000), "Trip now has more than one #goal line, so its target stays $300.00."),
		(.goalLineNotPositive(goal: "Trip", target: 30_000), "The #goal line on Trip has an amount of zero or less, so its target stays $300.00."),
		(.envelopeUnarchived(envelope: "Gifts"), "Gifts is visible in Actual, so it's no longer archived."),
		(.billRestarted(bill: "Gym", filing: .bill, account: "Checking"), "Gym was restarted in Actual, so it isn't paused anymore."),
		(.billRestarted(bill: nil, filing: .bill, account: "Checking"), "An unnamed bill from Checking was restarted in Actual, so it isn't paused anymore."),
		(.billRestarted(bill: nil, filing: .paycheck, account: "Checking"), "An unnamed paycheck into Checking was restarted in Actual, so it isn't paused anymore."),
		(.billRestarted(bill: nil, filing: .scheduled, account: "Checking"), "An unnamed scheduled transaction in Checking was restarted in Actual, so it isn't paused anymore."),
		(.billRestarted(bill: nil, filing: .paycheck, account: nil), "An unnamed paycheck was restarted in Actual, so it isn't paused anymore."),
		(.billRenamed(from: "Gym", to: "Climbing"), "Gym was renamed Climbing in Actual, so we renamed it here too."),
		(.tagRenamed(from: "med", to: "health", bucket: "medical"), "#med was renamed #health in Actual and still counts toward Medical."),
		(.tagRenamed(from: "med", to: "health", bucket: "none"), "#med was renamed #health in Actual and is still left out of tax buckets."),
		(.tagKeepsItsBucket(from: "med", to: "health", stays: "hsa", dropped: "medical"), "#med was renamed #health in Actual, but #health already had its own tax bucket, so its transactions count toward HSA contributions, not Medical. The totals for both can change."),
		(.tagKeepsItsBucket(from: "med", to: "health", stays: "none", dropped: "medical"), "#med was renamed #health in Actual, but #health was already set to Leave out, so its transactions are now left out of tax buckets instead of counting toward Medical. The Medical total can change."),
		(.tagKeepsItsBucket(from: "med", to: "health", stays: "medical", dropped: "none"), "#med was renamed #health in Actual, but #health already counted toward Medical, so its transactions now count toward Medical instead of being left out. The Medical total can change."),
		(.setAsideStays(card: "Grocer Gift Card", amount: 3_000, from: "Gift cards", to: "Dining", month: Month(year: 2027, month: 3), followsAnother: false, hidden: []), "A transaction on Grocer Gift Card was deleted or moved off the card in Actual, so $30.00 stays budgeted in Dining for March 2027, and Move Budget can move it to Gift cards."),
		(.setAsideStays(card: "Grocer Gift Card", amount: 3_000, from: "Gift cards", to: nil, month: Month(year: 2027, month: 3), followsAnother: false, hidden: []), "A transaction on Grocer Gift Card was deleted or moved off the card in Actual, so $30.00 stays in To Budget for March 2027, and Move Budget can move it to Gift cards."),
		(.setAsideStays(card: "Grocer Gift Card", amount: 3_000, from: nil, to: "Gift cards", month: Month(year: 2027, month: 3), followsAnother: false, hidden: ["Gift cards"]), "A transaction on Grocer Gift Card was deleted or moved off the card in Actual, so $30.00 stays budgeted in Gift cards for March 2027, and Move Budget can move it to To Budget. Gift cards is hidden, so Move Budget lists it only while View › Show Hidden Envelopes is on."),
		(.setAsideStays(card: "Grocer Gift Card", amount: 3_000, from: "Store cards", to: "Gift cards", month: Month(year: 2027, month: 3), followsAnother: true, hidden: []), "After that, Move Budget can move $30.00 from Gift cards to Store cards for March 2027."),
		(.cardRowChanged(card: "Grocer Gift Card", movedTo: nil, amount: 3_000, from: "Dining", to: "Fun", month: Month(year: 2027, month: 3), followsAnother: false, hidden: []), "A transaction on Grocer Gift Card was changed in Actual, and Move Budget can move $30.00 from Dining to Fun for March 2027 to match it."),
		(.cardRowChanged(card: "Grocer Gift Card", movedTo: nil, amount: 3_000, from: nil, to: "Fun", month: Month(year: 2027, month: 3), followsAnother: false, hidden: []), "A transaction on Grocer Gift Card was changed in Actual, and Move Budget can move $30.00 from To Budget to Fun for March 2027 to match it."),
		(.cardRowChanged(card: "Grocer Gift Card", movedTo: "Store Card", amount: 3_000, from: "Store cards", to: "Gift cards", month: Month(year: 2027, month: 3), followsAnother: false, hidden: ["Store cards", "Gift cards"]), "A transaction on Grocer Gift Card was moved to Store Card in Actual, and Move Budget can move $30.00 from Store cards to Gift cards for March 2027 to match it. Store cards and Gift cards are hidden, so Move Budget lists them only while View › Show Hidden Envelopes is on."),
		(.cardRowChanged(card: "Grocer Gift Card", movedTo: nil, amount: 3_000, from: "Gift cards", to: "Fun", month: Month(year: 2027, month: 3), followsAnother: true, hidden: []), "After that, Move Budget can move $30.00 from Gift cards to Fun for March 2027."),
	])
	func everyEditSaysWhatWeDid(edit: ActualEdit, words: String) {
		#expect(ActualEditWords.lines([edit], format: MoneyFormat()) == [words])
	}

	@Test func theUpgradePageComesBeforeTheChangesAreRead() async throws {
		library.importedEdits = [.goalReopened(goal: "Trip")]
		library.importedOfferDue = true
		let workspace = makeWorkspace()
		await workspace.importActualZip(zip, skippingUpgrade: false)
		#expect(workspace.actualEdits == [.goalReopened(goal: "Trip")])
		let flow = try #require(workspace.onboarding)
		#expect(flow.step == .upgrade && workspace.isImportFollowUpPending, "the summary waits for onboarding to end")
		flow.skipUpgrade()
		#expect(workspace.onboarding == nil && workspace.isImportFollowUpPending)
		workspace.dismissActualEdits()
		#expect(!workspace.isImportFollowUpPending)
	}

	@Test func anImportThatOnlyWorksOnTryAgainSaysWhatChangedToo() async {
		library.importedEdits = [.goalReopened(goal: "Trip")]
		library.importError = .Storage(message: "disk full")
		let workspace = makeWorkspace()
		await workspace.importActualZip(zip)
		#expect(workspace.actualEdits.isEmpty)
		library.importError = nil
		await workspace.retryFailedAction()
		#expect(workspace.actualEdits.isEmpty, "not before it's saved")
		await workspace.saveImport()
		#expect(workspace.actualEdits.count == 1)
	}

	@Test func theChangesNeverFollowThePersonToAnotherBudget() async {
		library.importedEdits = [.goalReopened(goal: "Trip")]
		let workspace = makeWorkspace()
		await workspace.importActualZip(zip)
		await workspace.closeBudget()
		#expect(workspace.actualEdits.isEmpty)

		await workspace.importActualZip(zip)
		library.importedEdits = []
		await workspace.importActualZip(zip)
		#expect(workspace.actualEdits.isEmpty)
	}

	@Test func anUnchangedFileSaysNothing() async {
		let workspace = makeWorkspace()
		await workspace.importActualZip(zip)
		#expect(workspace.phase == .open && !workspace.isImportFollowUpPending)
	}

	@Test(arguments: [("en_US", "MM/dd/yyyy"), ("en_GB", "dd/MM/yyyy"), ("de_DE", "dd.MM.yyyy"), ("nl_NL", "dd-MM-yyyy"), ("sv_SE", "yyyy-MM-dd"), ("ja_JP", nil)] as [(String, String?)])
	func aSystemDateFormatGoesToActualOnlyWhenActualHasIt(locale: String, format: String?) {
		#expect(DatePreferences.actualFormat(.system, locale: Locale(identifier: locale)) == format)
	}

	@Test func chosenDateSettingsAreWrittenTheWayActualStoresThem() {
		let options = ActualExportOptions.following(.dayMonthYear, .monday, addingNotes: false)
		#expect(options == ActualExportOptions(noteLines: false, dateFormat: "dd/MM/yyyy", firstDayOfWeek: "1"))
		#expect(ActualExportOptions.following(.yearMonthDay, .sunday, addingNotes: true).firstDayOfWeek == "0")
		#expect(ActualExportOptions.following(.monthDayYear, .saturday, addingNotes: true).firstDayOfWeek == "6")
	}
}
