import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// With the real core's starter envelopes, Paycheck Deductions included, the
/// preview beside the question listed every one at full height. The two panes
/// grew past the window and centered the question in that height, so Continue
/// sat below the window's bottom edge however tall the window was.
@MainActor
@Suite(.serialized)
struct OnboardingWindowFitTests {
	static let widths: [CGFloat] = [927, 1024, 1280]

	@Test(arguments: [OnboardingFlow.Step.envelopes, .assign])
	func aStepWithEveryStarterEnvelopeFitsTheMinimumWindow(at step: OnboardingFlow.Step) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-onboarding-fit-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels)
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		await flow.loadCurrencies()
		flow.choose(source: .fresh)
		var guardrail = 0
		while flow.step != step, guardrail < 20 {
			if flow.step == .paycheckSavings { flow.setup.hasRetirementPlan = true }
			await flow.advance()
			guardrail += 1
		}
		try #require(flow.step == step, "reached \(step), stopped at \(flow.step): \(String(describing: flow.problem))")
		try #require(flow.picks.pickedCount >= 14, "\(flow.picks.pickedCount) picked")
		if step == .assign {
			try #require(flow.previewSheet?.groups.contains { $0.name == "Paycheck Deductions" && !$0.hidden } == true)
		}

		let minimum = WorkspaceWindow.minimumSize
		let primary = step == .assign ? OnboardingWords.Assign.open : OnboardingWords.Chrome.continue
		for width in Self.widths {
			let size = CGSize(width: width, height: minimum.height)
			let texts = try DrawnText.texts(in: OnboardingView(flow: flow, chooseZip: {}), size: size)
			#expect(texts.contains { $0.contains(primary) }, "\(step) at \(Int(width))×\(Int(size.height)) draws \(primary) inside the window: \(texts)")
		}
		let preview = NSHostingController(rootView: OnboardingPreviewPane(flow: flow, isCovered: false, lockupMoved: { _ in }))
		let asked = preview.sizeThatFits(in: CGSize(width: 1280 - Size.onboardingPane, height: minimum.height)).height
		#expect(asked <= minimum.height, "the preview crops its envelopes: it asks for \(Int(asked)) of \(Int(minimum.height))")
		await workspace.closeBudget()
	}
}
