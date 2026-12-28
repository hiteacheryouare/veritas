import Foundation
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport

/// D85 section 5: onboarding asks for the backup folder, and the step can be skipped.
@MainActor
struct OnboardingBackupStepTests {
	let library = OnboardingLibrary()
	let folder = TestFolder("onboarding")
	let settings = InMemoryBudgetSettings()
	let defaults = UserDefaults(suiteName: TestDefaults.suite("veritas-onboarding-backups"))!

	private func flow(settings: InMemoryBudgetSettings? = nil) async throws -> OnboardingFlow {
		let workspace = WorkspaceModel(library: library, localSettings: settings ?? self.settings, format: MoneyFormat(), hints: FirstTimeHints(defaults: defaults, preferences: defaults), panels: folder.panels)
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		await flow.loadCurrencies()
		return flow
	}

	private func walk(_ flow: OnboardingFlow, to step: OnboardingFlow.Step) async {
		var guardrail = 0
		while flow.step != step, guardrail < 20 {
			await flow.advance()
			guardrail += 1
		}
	}

	@Test func theStepComesBeforeTheLastOneWhenTheMacHasNoBackupFolder() async throws {
		let fresh = try await flow()
		#expect(fresh.path == [.hello, .source, .experience, .lesson, .basics, .income, .paycheckSavings, .accounts, .envelopes, .backups, .assign])
		fresh.choose(source: .actual)
		#expect(fresh.path == [.hello, .source, .importFile, .experience, .backups, .ready])
	}

	@Test func theStepIsLeftOutWhenTheMacAlreadyHasAFolder() async throws {
		try settings.rememberBackupFolder(URL(filePath: "/backups"))
		let flow = try await flow()
		#expect(!flow.path.contains(.backups))
		#expect(!flow.asksForBackupFolder)
	}

	@Test func choosingAFolderMakesItTheMacsBackupFolder() async throws {
		let flow = try await flow()
		await walk(flow, to: .backups)
		#expect(flow.step == .backups)

		let chosen = URL(filePath: "/Users/someone/Documents/Veritas Backups", directoryHint: .isDirectory)
		await flow.chooseBackupFolder(chosen)
		#expect(flow.backupFolder == chosen)
		#expect(settings.backupFolder() == chosen)

		await flow.advance()
		#expect(flow.step == .assign)
	}

	@Test func skippingLeavesNoFolderSoTheBannerKeepsAsking() async throws {
		let flow = try await flow()
		await walk(flow, to: .backups)

		flow.skipBackupFolder()

		#expect(flow.step == .assign)
		#expect(flow.backupFolder == nil)
		#expect(settings.backupFolder() == nil)
		#expect(settings.backupSchedule(for: URL(filePath: "/tmp/budget")) == .daily, "on by default, so the banner asks until a folder is set")
	}

	@Test func theStepIsntOfferedAgainOnceItWasAnswered() async throws {
		let first = try await flow()
		await walk(first, to: .backups)
		await first.chooseBackupFolder(URL(filePath: "/backups"))

		let second = try await flow()
		#expect(!second.path.contains(.backups))
	}
}
