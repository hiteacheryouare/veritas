import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// Renders every onboarding screen, light and dark, into target/screenshots/onboarding
/// for design review (§5.3). Offscreen, so it needs no UI automation permission.
@MainActor
struct OnboardingScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/onboarding")
		.standardizedFileURL

	private func flow(at step: OnboardingFlow.Step, source: OnboardingFlow.Source = .fresh) async throws -> OnboardingFlow {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		await flow.loadCurrencies()
		flow.choose(source: source)
		var guardrail = 0
		while flow.step != step, guardrail < 20 {
			await flow.advance()
			guardrail += 1
		}
		return flow
	}

	private func shot(_ step: OnboardingFlow.Step, named name: String, source: OnboardingFlow.Source = .fresh, prepare: (OnboardingFlow) -> Void = { _ in }) async throws {
		let flow = try await flow(at: step, source: source)
		prepare(flow)
		try render(OnboardingView(flow: flow, chooseZip: {}).frame(width: 1028, height: 700), named: name)
	}

	@Test func hello() async throws { try await shot(.hello, named: "1-hello") }
	@Test func source() async throws { try await shot(.source, named: "2-source") }
	@Test func experience() async throws { try await shot(.experience, named: "3-experience") }
	@Test func lesson() async throws { try await shot(.lesson, named: "4-lesson") }

	@Test func lessonDone() async throws {
		try await shot(.lesson, named: "5-lesson-done") { flow in
			for envelope in flow.lesson.envelopes { flow.lesson.place(into: envelope.id) }
		}
	}

	@Test func basics() async throws { try await shot(.basics, named: "6-basics") }
	@Test func income() async throws { try await shot(.income, named: "7-income") }
	@Test func paycheckSavings() async throws { try await shot(.paycheckSavings, named: "8-401k-and-hsa") }
	@Test func accounts() async throws { try await shot(.accounts, named: "9-accounts") }

	@Test func accountsWithAProblem() async throws {
		try await shot(.accounts, named: "10-accounts-problem") { flow in
			flow.setup.accounts[0].balance = "2,140.18+"
		}
	}

	@Test func importFile() async throws { try await shot(.importFile, named: "11-import", source: .actual) }

	private func render(_ view: some View, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceWindow))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
