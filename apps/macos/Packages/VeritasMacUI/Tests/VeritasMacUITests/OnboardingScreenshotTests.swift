import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// Renders every onboarding screen, light and dark, at the two-pane size and
/// the narrow one, into target/screenshots/onboarding for design review (§5.3).
/// Offscreen, so it needs no UI automation permission.
@MainActor
@Suite(.processGlobals)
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

	private func shot(
		_ step: OnboardingFlow.Step,
		named name: String,
		source: OnboardingFlow.Source = .fresh,
		sizes: [CGSize] = [CGSize(width: 1280, height: 800), CGSize(width: 900, height: 560)],
		prepare: (OnboardingFlow) -> Void = { _ in }
	) async throws {
		let flow = try await flow(at: step, source: source)
		prepare(flow)
		for size in sizes {
			try render(OnboardingView(flow: flow, chooseZip: {}).frame(width: size.width, height: size.height), named: "\(name)-\(Int(size.width))")
		}
	}

	@Test func hello() async throws { try await shot(.hello, named: "1-hello") }
	@Test func source() async throws { try await shot(.source, named: "2-source") }
	@Test func sourceWithAnImport() async throws { try await shot(.source, named: "2-source-actual") { $0.choose(source: .actual) } }
	@Test func experience() async throws { try await shot(.experience, named: "3-experience") }

	/// The story with a choice made at each step, then its first step before one.
	@Test func lesson() async throws {
		let sizes = [CGSize(width: 1440, height: 900), CGSize(width: 1280, height: 800), CGSize(width: 1000, height: 640), CGSize(width: 927, height: 560)]
		let picks: [BudgetLesson.Choice] = [.untilPayday, .billLeft, .groceriesFromFun, .nextRent, .repairLeft, .keepLeftovers]
		let flow = try await flow(at: .lesson)
		await flow.lesson.begin()
		func shoot(_ name: String) throws {
			for size in sizes {
				try render(OnboardingView(flow: flow, chooseZip: {}).frame(width: size.width, height: size.height), named: "\(name)-\(Int(size.width))")
			}
		}
		try shoot("4-lesson-0-start")
		for (index, pick) in picks.enumerated() {
			await flow.lesson.pick(pick)
			try shoot("4-lesson-\(index + 1)-\(pick.rawValue)")
			await flow.lesson.next()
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

	@Test func envelopes() async throws { try await shot(.envelopes, named: "11-envelopes") }

	@Test func incomeTyped() async throws {
		try await shot(.income, named: "12-income-typed") { flow in
			flow.paycheckText = "2,400.50"
			flow.cadence = .everyTwoWeeks
		}
	}

	@Test func incomeWithThePayday() async throws {
		try await AppClock.$override.withValue(AppClock(day: "2026-12-21")) {
			let wholeQuestion = [CGSize(width: 1280, height: 1000), CGSize(width: 900, height: 1100)]
			try await shot(.income, named: "12b-income-payday", sizes: wholeQuestion) { flow in
				flow.paycheckText = "2,400.50"
				flow.cadence = .twiceMonthly
				flow.picksNextPayday = true
				flow.nextPayday = CivilDate.date("2027-01-05") ?? flow.nextPayday
			}
			try await shot(.income, named: "12d-income-payday-last-day", sizes: wholeQuestion) { flow in
				flow.paycheckText = "2,400.50"
				flow.cadence = .monthly
				flow.picksNextPayday = true
				flow.nextPayday = CivilDate.date("2026-12-30") ?? flow.nextPayday
			}
			try await shot(.income, named: "12c-income-payday-refused", sizes: wholeQuestion) { flow in
				flow.paycheckText = "2,400.50"
				flow.cadence = .weekly
				flow.picksNextPayday = true
				flow.nextPayday = CivilDate.date("2026-12-20") ?? flow.nextPayday
			}
		}
	}

	@Test func assign() async throws { try await shot(.assign, named: "13-assign") }
	@Test func importFile() async throws { try await shot(.importFile, named: "14-import", source: .actual) }
	@Test func ynab() async throws { try await shot(.importFile, named: "15-import-ynab", source: .ynab) }

	private static let long = "The Winterbourne-Okonkwo family household budget and shared savings"
	private static let windows = [CGSize(width: 1280, height: 800), CGSize(width: 927, height: 560)]

	private func importing(_ source: OnboardingFlow.Source, _ library: any BudgetLibrary) async throws -> OnboardingFlow {
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		flow.choose(source: source)
		while flow.step != .importFile { await flow.advance() }
		return flow
	}

	private func shoot(_ flow: OnboardingFlow, named name: String) throws {
		for size in Self.windows {
			try render(OnboardingView(flow: flow, chooseZip: {}).frame(width: size.width, height: size.height), named: "\(name)-\(Int(size.width))")
		}
	}

	@Test func importThatCantBeRead() async throws {
		let flow = try await importing(.actual, StubLibrary(readOnly: nil, importError: .NotAnActualBudget(message: "In Actual, choose Settings › Export data, then import the zip it saves here.")))
		await flow.importActualZip(StubLaunch.zip)
		try shoot(flow, named: "16-import-problem")
	}

	@Test func save() async throws {
		let flow = try await importing(.actual, StubLibrary(readOnly: nil, importError: nil))
		await flow.importActualZip(StubLaunch.zip)
		flow.arrived()
		try shoot(flow, named: "17-save-actual")
		try shoot(try await self.flow(at: .save), named: "17-save-new")
	}

	@Test func saveThatFailed() async throws {
		let words = "We couldn't save \(Self.long) there. If the drive is full, free up some space, or choose another place."
		let errors: [(String, any Error)] = [("long", DocumentError.io(words)), ("storage", FfiError.Storage(message: "disk I/O error")), ("bug", FfiError.Internal(message: "a stand-in"))]
		for (name, error) in errors {
			let flow = try await importing(.actual, UnsavableLibrary(name: name == "long" ? Self.long : "Household", error: error))
			await flow.importActualZip(StubLaunch.zip)
			await flow.advance()
			try #require(flow.saveFailure != nil)
			try shoot(flow, named: "18-save-problem-\(name)")
		}
	}

	private struct UnsavableLibrary: BudgetLibrary {
		let name: String
		let error: any Error
		private var stub: StubLibrary { StubLibrary(readOnly: nil, importError: nil) }

		private final class Draft: BudgetDraft {
			let session: any BudgetSession
			let error: any Error
			init(_ session: any BudgetSession, _ error: any Error) { (self.session, self.error) = (session, error) }
			func save(to document: URL) async throws -> any BudgetSession { throw error }
			func discard() async {}
		}

		func open(document: URL) async throws -> any BudgetSession { try await stub.open(document: document) }
		func readActualZip(_ zip: URL) async throws -> any BudgetDraft {
			let session = StubSession(readOnly: nil)
			_ = session.rename(to: name)
			return Draft(session, error)
		}
		func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { try await stub.createBudget(budget, saveAs: document) }
		func currencies() async throws -> [CurrencyOption] { try await stub.currencies() }
		func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try await stub.evaluateAmount(text, style: style) }
	}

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
