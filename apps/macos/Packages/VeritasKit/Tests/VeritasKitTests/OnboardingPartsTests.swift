import Foundation
import Testing
import VeritasCore
import VeritasKit

@MainActor
struct PaycheckLessonTests {
	@Test func fillingEveryEnvelopeBringsToBudgetToZero() {
		let lesson = PaycheckLesson()
		#expect(lesson.toBudget == 240_000)
		for id in ["rent", "groceries", "student-loan", "fun", "vacation"] {
			#expect(lesson.place(into: id))
		}
		#expect(lesson.toBudget == 0)
		#expect(lesson.isComplete)
		#expect(lesson.completions == 1)
		#expect(lesson.envelopes.first { $0.id == "vacation" }?.filled == 37_000)
	}

	@Test func theOpenEnvelopeWaitsForTheOthers() {
		let lesson = PaycheckLesson()
		#expect(lesson.holdsOpenEnvelope)
		#expect(!lesson.place(into: "vacation"))
		#expect(!lesson.isAccepting("vacation"))
		for id in ["rent", "groceries", "student-loan", "fun"] { lesson.place(into: id) }
		#expect(!lesson.holdsOpenEnvelope)
		#expect(lesson.isAccepting("vacation"))
	}

	@Test func anEnvelopeTakesItsAmountOnlyOnce() {
		let lesson = PaycheckLesson()
		#expect(lesson.place(into: "rent"))
		#expect(!lesson.place(into: "rent"))
		#expect(lesson.toBudget == 120_000)
	}

	@Test func nothingIsAcceptedOnceItIsComplete() {
		let lesson = PaycheckLesson()
		for id in ["rent", "groceries", "student-loan", "fun", "vacation"] { lesson.place(into: id) }
		#expect(!lesson.isAccepting("rent"))
		#expect(!lesson.place(into: "nope"))
	}

	@Test func resettingStartsOverButKeepsTheCompletionCount() {
		let lesson = PaycheckLesson()
		for id in ["rent", "groceries", "student-loan", "fun", "vacation"] { lesson.place(into: id) }
		lesson.reset()
		#expect(lesson.toBudget == 240_000)
		#expect(lesson.envelopesLeft == 5)
		#expect(lesson.lastPlaced == nil)
	}
}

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
		let suite = "veritas-hints-tests-\(UUID().uuidString)"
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

struct OnboardingCopyTests {
	private static let lines: [String] = [
		OnboardingWords.Hello.title, OnboardingWords.Hello.line, OnboardingWords.Hello.start,
		OnboardingWords.Source.title, OnboardingWords.Source.line, OnboardingWords.Source.freshTitle,
		OnboardingWords.Import.title, OnboardingWords.Import.foundTitle,
		OnboardingWords.Experience.title, OnboardingWords.Experience.line,
		OnboardingWords.Lesson.title, OnboardingWords.Lesson.line, OnboardingWords.Lesson.doneTitle, OnboardingWords.Lesson.doneLine,
		OnboardingWords.Basics.title, OnboardingWords.Income.title, OnboardingWords.Income.line,
		OnboardingWords.PaycheckSavings.title, OnboardingWords.Accounts.title, OnboardingWords.Accounts.line,
		OnboardingWords.Envelopes.title, OnboardingWords.Envelopes.line, OnboardingWords.Backups.title, OnboardingWords.Backups.line,
		OnboardingWords.Assign.title, OnboardingWords.Assign.line(zero: "$0.00"), OnboardingWords.Assign.overLine, OnboardingWords.Assign.nextPaycheck, OnboardingWords.Lesson.overspendLine, OnboardingWords.BankFile.line,
		OnboardingWords.Ready.title, OnboardingWords.Nudge.line
	]

	@Test func noReassuranceOrFillerPhrases() {
		let banned = ["don't worry", "no worries", "nothing is uploaded", "exactly as", "kept as it is", "rest assured", "seamless", "effortless", "journey", "unlock", "powerful", "welcome to"]
		for line in Self.lines {
			for phrase in banned {
				#expect(!line.lowercased().contains(phrase), "\"\(line)\" contains \"\(phrase)\"")
			}
		}
	}

	@Test func everyScreenTitleIsOneShortSentence() {
		for line in [OnboardingWords.Hello.title, OnboardingWords.Source.title, OnboardingWords.Experience.title, OnboardingWords.Lesson.title, OnboardingWords.Basics.title, OnboardingWords.Income.title, OnboardingWords.PaycheckSavings.title, OnboardingWords.Accounts.title, OnboardingWords.Envelopes.title, OnboardingWords.Backups.title, OnboardingWords.Assign.title] {
			#expect(line.count <= 70, "\(line)")
		}
	}

	@Test func onlyScreensThatAskForADecisionHaveAQuestionForATitle() {
		let decisions = [OnboardingWords.Source.title, OnboardingWords.Experience.title, OnboardingWords.Lesson.title, OnboardingWords.PaycheckSavings.title]
		let names = [OnboardingWords.Hello.title, OnboardingWords.Basics.title, OnboardingWords.Income.title, OnboardingWords.Accounts.title, OnboardingWords.Envelopes.title, OnboardingWords.Backups.title, OnboardingWords.Assign.title, OnboardingWords.Ready.title]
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

	@Test func theReadyLineSaysWhenTheMonthIsOverbudgeted() {
		#expect(OnboardingWords.Ready.line(toBudget: "$120.00", month: "December", isAssigned: false, isOver: true) == "December is overbudgeted by $120.00.")
		#expect(OnboardingWords.Ready.line(toBudget: "$0.00", month: "December", isAssigned: true) == "December is assigned.")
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
		for line in [OnboardingWords.Experience.someLine, OnboardingWords.Experience.newLine] {
			#expect(line.hasPrefix("A one-minute lesson"))
		}
		#expect(OnboardingWords.Experience.someLine != OnboardingWords.Experience.newLine, "the two answers turn on different help (HelpLevel.detail)")
	}

	@Test func theWelcomeSaysHowLongItTakes() {
		#expect(OnboardingWords.Hello.line.contains("about five minutes"))
	}
}
