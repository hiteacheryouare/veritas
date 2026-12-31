import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

@MainActor
struct OnboardingViewTests {
	@Test func theHelloScreenSaysHowABudgetCanStart() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		let text = try DrawnText.texts(in: OnboardingView(flow: flow, chooseZip: {}), size: CGSize(width: 1028, height: 700)).joined(separator: " ")
		#expect(text.contains(OnboardingWords.Hello.title), "\(text)")
		#expect(text.contains("from Actual or YNAB"), "\(text)")
	}

	/// Every step's Continue sits in a footer below the scrolling content, so a
	/// short window still shows it. A scroll view draws nothing when rendered
	/// here, so Continue is drawn only when it is outside the scrolling part.
	@Test(arguments: [OnboardingFlow.Step.source, .experience, .basics, .income, .paycheckSavings, .accounts, .save, .envelopes])
	func continueStaysInAShortWindow(at step: OnboardingFlow.Step) async throws {
		let flow = try await flow(at: step)
		let texts = try DrawnText.texts(in: OnboardingView(flow: flow, chooseZip: {}), size: CGSize(width: 1280, height: 420))
		let primary = step == .save ? OnboardingWords.Save.save : OnboardingWords.Chrome.continue
		#expect(texts.contains { $0.split(separator: " ").contains(Substring(primary)) }, "\(step): \(texts)")
	}

	@Test func thePreviewShowsTheImportBeforeItsSaved() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		flow.choose(source: .actual)
		while flow.step != .importFile { await flow.advance() }
		let size = CGSize(width: 760, height: 1600)
		func preview() throws -> String {
			try DrawnText.texts(in: OnboardingPreviewPane(flow: flow, isCovered: false), size: size).joined(separator: " ")
		}
		#expect(try !preview().contains(OnboardingWords.Preview.noEnvelopes), "an import doesn't pick envelopes")
		await flow.importActualZip(URL(filePath: "/tmp/household.zip"))
		flow.arrived()
		let found = try #require(flow.found)
		let account = try #require(found.overview.accounts.first), envelope = try #require(found.sheet?.groups.first { !$0.isIncome && !$0.hidden }?.envelopes.first { !$0.hidden })
		let shown = try preview()
		for word in [found.name, account.name, envelope.name, flow.format.currency(account.balance)] { #expect(shown.contains(word), "\(word) in \(shown)") }
		#expect(workspace.phase == .empty)
	}

	@Test func theFillArrivesInOrderAndEndsWithinItsTime() {
		let accounts = (0..<30).map { PreviewFill.Part.account($0).step }, envelopes = (0..<300).map { PreviewFill.Part.envelope($0).step }
		#expect(accounts.prefix(6) == [0, 1, 2, 3, 4, 4] && accounts.max() == 4)
		#expect(PreviewFill.Part.toBudget.step == 5)
		#expect(envelopes.first == 6 && envelopes.max() == 12)
		#expect(Motion.staged(12).curve.delay + Motion.Duration.fast <= Motion.Duration.stage)
		#expect(PreviewFill.barsStart + Motion.settle.duration <= Motion.Duration.stage)
	}

	private func flow(at step: OnboardingFlow.Step) async throws -> OnboardingFlow {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		await flow.loadCurrencies()
		flow.choose(source: .fresh)
		var guardrail = 0
		while flow.step != step, guardrail < 20 {
			await flow.advance()
			guardrail += 1
		}
		try #require(flow.step == step, "reached \(step)")
		return flow
	}

	@Test func theBankFileStepSendsACSVToTheFileMenuItemThatTakesIt() {
		#expect(OnboardingWords.BankFile.csvElsewhere.contains("File › \(VeritasCommands.importMenu) › \(VeritasCommands.bankFile)"))
	}

	@Test func celebrationsAndNudgesHoldsTheHintReset() {
		let entries = SettingsCatalog.entries().filter { $0.group == .nudges }
		#expect(entries.map(\.title).contains("Reset All Hints"))
	}
}

@MainActor
@Suite(.serialized, .processGlobals)
struct BankFileAccountMenuTests {
	@MainActor private final class Frames {
		var menu = CGRect.null
	}

	/// A long account name used to hold the menu at its full width, past the edge of the step.
	@Test func theBankFileAccountMenuShrinksToFitTheStep() async throws {
		let accounts = [(id: "a", name: "Checking"), (id: "b", name: "Joint household checking account at the credit union downtown")]
		let frames = Frames()
		let width: CGFloat = 320
		let window = TakeoverWindow(size: CGSize(width: width, height: 120)) {
			BankFileAccountMenu(accounts: accounts, selection: .constant("b"))
				.frame(width: width, alignment: .leading)
				.environment(\.frameReported) { id, frame in if id == "onboarding.bankFile.account" { frames.menu = frame } }
		}
		defer { window.close() }
		try #require(await window.until { !frames.menu.isNull })
		#expect(frames.menu.maxX <= width + 0.5, "the menu ends at \(frames.menu.maxX), past the \(width) wide step")

		frames.menu = .null
		let roomy = TakeoverWindow(size: CGSize(width: 800, height: 120)) {
			BankFileAccountMenu(accounts: accounts, selection: .constant("a"))
				.frame(width: 800, alignment: .leading)
				.environment(\.frameReported) { id, frame in if id == "onboarding.bankFile.account" { frames.menu = frame } }
		}
		defer { roomy.close() }
		try #require(await roomy.until { !frames.menu.isNull })
		#expect(frames.menu.maxX < 800, "with room, it keeps its own width and doesn't stretch to the edge")
	}
}
