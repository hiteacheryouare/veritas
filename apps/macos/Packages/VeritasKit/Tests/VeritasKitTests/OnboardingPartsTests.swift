import Foundation
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport

@MainActor
struct EnvelopePicksTests {
	private func sheet() async throws -> BudgetMonth {
		try await OnboardingSession().budgetMonth(OnboardingSession.month, today: "2026-12-06")
	}

	@Test func carInsuranceAndMedicalAreUsual() {
		#expect(EnvelopePicks.usual.isSuperset(of: ["Car Insurance", "Medical"]))
		#expect(EnvelopePicks.usual.count == 14)
	}

	@Test func theUsualNamesStartPickedAndIncomeAndDeductionsAreLeftOut() async throws {
		let picks = EnvelopePicks()
		picks.load(from: try await sheet())
		#expect(picks.groups.map(\.name) == ["Usual Bills", "Fun", "Saving"])
		#expect(picks.pickedCount == 5)
	}

	@Test func togglingChangesWhichEnvelopesAreHidden() async throws {
		let picks = EnvelopePicks()
		picks.load(from: try await sheet())
		let before = picks.commands
		#expect(before.contains(.setCategoryHidden(categoryId: "hobbies", hidden: true)))
		#expect(before.contains(.setCategoryHidden(categoryId: "vacation", hidden: true)))
		#expect(!before.contains(.setCategoryHidden(categoryId: "rent", hidden: true)))
		picks.toggle("hobbies")
		#expect(!picks.commands.contains(.setCategoryHidden(categoryId: "hobbies", hidden: true)))
	}

	@Test func aGroupWithNothingPickedIsHiddenWhole() async throws {
		let picks = EnvelopePicks()
		picks.load(from: try await sheet())
		picks.toggle("rent")
		picks.toggle("groceries")
		#expect(picks.commands.contains(.setCategoryGroupHidden(groupId: "g-usual", hidden: true)))
	}

	@Test func reloadingKeepsWhatWasChosen() async throws {
		let picks = EnvelopePicks()
		let sheet = try await sheet()
		picks.load(from: sheet)
		picks.toggle("hobbies")
		picks.load(from: sheet, keepingChoices: true)
		#expect(picks.groups.flatMap(\.envelopes).first { $0.id == "hobbies" }?.isPicked == true)
	}
}

struct FirstTimeHintsTests {
	@Test func resettingBringsBackTheTourButNotOnboarding() {
		let suite = TestDefaults.suite("veritas-hints-tests")
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let hints = FirstTimeHints(defaults: defaults)
		hints.hasSeenOnboarding = true
		defaults.set(true, forKey: GuidedTour.finishedKey)
		hints.resetAll()
		#expect(!defaults.bool(forKey: GuidedTour.finishedKey))
		#expect(hints.hasSeenOnboarding)
	}
}

struct LearnArticleTests {
	@Test func theArticleIsOnTheProjectSiteAtItsOneAddress() throws {
		let url = try #require(LearnArticle.zeroSumBudgeting)
		#expect(url.scheme == "https")
		#expect(url.host == "hiteacheryouare.github.io")
		#expect(url.absoluteString == "https://hiteacheryouare.github.io/veritas/learn/zero-sum-budgeting/")
	}
}

struct ProblemReportTests {
	@Test func aReportOpensTheProjectsIssuesPage() {
		#expect(ProblemReport.title == "Report a Problem…")
		#expect(ProblemReport.page?.absoluteString == "https://github.com/hiteacheryouare/veritas/issues")
	}
}

struct OnboardingCopyTests {
	private static let lines: [String] = [
		OnboardingWords.Hello.title, OnboardingWords.Hello.line, OnboardingWords.Hello.start,
		OnboardingWords.Source.title, OnboardingWords.Source.title(.fresh), OnboardingWords.Experience.importLine,
		OnboardingWords.Import.title, OnboardingWords.Save.title,
		OnboardingWords.Experience.title, OnboardingWords.Experience.line,
		OnboardingWords.Basics.title, OnboardingWords.Income.title, OnboardingWords.Income.line,
		OnboardingWords.PaycheckSavings.title, OnboardingWords.Accounts.title, OnboardingWords.Accounts.line,
		OnboardingWords.Envelopes.title, OnboardingWords.Envelopes.line, OnboardingWords.Backups.title, OnboardingWords.Backups.line,
		OnboardingWords.Assign.title, OnboardingWords.Assign.line(zero: "$0.00"), OnboardingWords.Assign.overLine, OnboardingWords.Assign.nextPaycheck, OnboardingWords.BankFile.line,
		OnboardingWords.Save.line(.actual), OnboardingWords.Save.line(.ynab), OnboardingWords.Save.line(.fresh), OnboardingWords.Nudge.line
	]

	@Test func whatWasFoundLeavesOutThePartsWithNone() {
		#expect(OnboardingWords.Save.found(accounts: 5, envelopes: 13, bills: 9, paychecks: 4) == "5 accounts, 13 envelopes, 9 bills and 4 paychecks")
		#expect(OnboardingWords.Save.found(accounts: 4, envelopes: 22, bills: 9) == "4 accounts, 22 envelopes and 9 bills")
		#expect(OnboardingWords.Save.found(accounts: 2, paychecks: 1) == "2 accounts and 1 paycheck")
		#expect(OnboardingWords.Save.found(accounts: 1, envelopes: 1) == "1 account and 1 envelope")
		#expect(OnboardingWords.Save.found(accounts: 0, envelopes: 0, bills: 1) == "1 bill")
		#expect(OnboardingWords.Save.found(accounts: 0) == nil)
	}

	@Test func noReassuranceOrFillerPhrases() {
		let banned = ["don't worry", "no worries", "nothing is uploaded", "exactly as", "kept as it is", "rest assured", "seamless", "effortless", "journey", "unlock", "powerful", "welcome to"]
		for line in Self.lines {
			for phrase in banned {
				#expect(!line.lowercased().contains(phrase), "\"\(line)\" contains \"\(phrase)\"")
			}
		}
	}

	@Test func everyScreenTitleIsOneShortSentence() {
		for line in [OnboardingWords.Hello.title, OnboardingWords.Source.title, OnboardingWords.Experience.title, OnboardingWords.Basics.title, OnboardingWords.Income.title, OnboardingWords.PaycheckSavings.title, OnboardingWords.Accounts.title, OnboardingWords.Envelopes.title, OnboardingWords.Save.title, OnboardingWords.Backups.title, OnboardingWords.Assign.title] {
			#expect(line.count <= 70, "\(line)")
		}
	}

	@Test func onlyScreensThatAskForADecisionHaveAQuestionForATitle() {
		let decisions = [OnboardingWords.Source.title, OnboardingWords.Experience.title, OnboardingWords.PaycheckSavings.title]
		let names = [OnboardingWords.Hello.title, OnboardingWords.Basics.title, OnboardingWords.Income.title, OnboardingWords.Accounts.title, OnboardingWords.Envelopes.title, OnboardingWords.Backups.title, OnboardingWords.Assign.title, OnboardingWords.Save.title]
		for title in decisions {
			#expect(title.hasSuffix("?"), "\(title)")
		}
		for title in names {
			#expect(!title.contains("?"), "\(title)")
		}
		#expect(OnboardingWords.Backups.title == "A folder for backups")
		#expect(OnboardingWords.Accounts.title == "Your accounts")
		#expect(OnboardingWords.Envelopes.title == "Your envelopes")
	}

	@Test func theAssignLineNamesZeroInTheBudgetsOwnFormat() {
		#expect(OnboardingWords.Assign.line(zero: "0,00 €") == "Fill the envelopes until To Budget reads 0,00 €.")
		#expect(!OnboardingWords.Assign.overLine.contains("$"))
		#expect(!TourWords.text(.toBudget).contains("$"))
	}

	@Test func laterIncomeLineNamesToBudget() {
		#expect(OnboardingWords.Assign.nextPaycheck == "Income you add later lands in To Budget, and you place it the same way.")
	}

	@Test func theTwoLessonAnswersPromiseTheSameLessonAndTheirOwnHelp() {
		for line in [OnboardingWords.Experience.line(.some, isImport: false), OnboardingWords.Experience.line(.new, isImport: false)] {
			#expect(line.contains("lesson"))
		}
		#expect(OnboardingWords.Experience.line(.some, isImport: false) != OnboardingWords.Experience.line(.new, isImport: false), "the two answers turn on different help (HelpLevel.detail)")
	}

	@Test func theWelcomeOffersBothWaysToStart() {
		#expect(OnboardingWords.Hello.line.contains("from Actual or YNAB") && OnboardingWords.Hello.line.contains("what's in your accounts today"))
	}
}
