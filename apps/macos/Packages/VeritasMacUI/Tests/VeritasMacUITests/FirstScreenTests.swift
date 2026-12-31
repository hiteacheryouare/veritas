import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The window with no budget open (design/layouts.md §19), into target/screenshots/first-screen.
@MainActor
@Suite(.serialized, .processGlobals)
struct FirstScreenTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/first-screen")
		.standardizedFileURL
	static let sizes = [CGSize(width: 1440, height: 900), CGSize(width: 1000, height: 640), CGSize(width: WorkspaceWindow.minimumSize.width, height: WorkspaceWindow.minimumSize.height)]

	private func model(recents names: [String] = []) -> WorkspaceModel {
		let recents = RecentBudgets(defaults: nil, locate: { _ in .here })
		for name in names.reversed() {
			recents.opened(name: name, document: URL(filePath: "/tmp/\(name).veritas"))
		}
		return WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), recents: recents, format: MoneyFormat(), offersBankFile: true)
	}

	private func screen(_ model: WorkspaceModel) -> some View {
		FirstScreenView(model: model, start: { _ in })
	}

	@Test(arguments: [OnboardingFlow.Source.fresh, .actual, .bankFile, .veritas])
	func eachPreview(for source: OnboardingFlow.Source) async throws {
		let model = model()
		model.chosenSource = source
		try await render(screen(model), at: Self.sizes[0], named: "1-\(source.rawValue)")
	}

	@Test func narrow() async throws {
		for size in Self.sizes.dropFirst() {
			try await render(screen(model()), at: size, named: "2-narrow")
		}
	}

	@Test func recentBudgets() async throws {
		for size in Self.sizes {
			try await render(screen(model(recents: ["Household", "Side Business 2026", "A Budget With a Rather Long Name"])), at: size, named: "3-recents")
		}
	}

	@Test func aFailureShowsAtTheTop() async throws {
		let model = model()
		model.alert = ErrorAlert(title: "This budget needs a newer version of Actual", message: "Open it in Actual 26.12.0 or newer, then export it again.")
		#expect(model.showsAlertOnFirstScreen, "it shows in place, not over the window")
		for size in Self.sizes {
			let texts = try DrawnText.texts(in: screen(model), size: size).joined(separator: " ")
			#expect(texts.contains(OnboardingWords.Chrome.continue), "Continue is still there to try again")
			try await render(screen(model), at: size, named: "4-failure")
		}
	}

	@Test func arrowsMoveTheChoiceTwoByThree() {
		let answers = OnboardingFlow.Source.allCases
		func moved(_ from: OnboardingFlow.Source?, _ key: KeyEquivalent) -> OnboardingFlow.Source? {
			AnswerGroup<OnboardingFlow.Source, EmptyView>.neighbor(of: from, toward: key, in: answers, columns: 2)
		}
		#expect(moved(.fresh, .rightArrow) == .actual)
		#expect(moved(.fresh, .downArrow) == .ynab)
		#expect(moved(.veritas, .downArrow) == .veritas, "nothing below the last row")
		#expect(moved(.actual, .upArrow) == .actual)
		#expect(moved(nil, .downArrow) == .fresh, "with recent budgets nothing is chosen yet")
	}

	@Test func returnOpensTheNewestRecentBudget() async throws {
		let model = model(recents: ["Household", "Side Business"])
		let window = TakeoverWindow { screen(model) }
		defer { window.close() }
		await window.settle(0.3)
		await window.press(.return)
		#expect(await window.until { model.overview?.document.lastPathComponent == "Household.veritas" })
		#expect(model.chosenSource == nil)
	}

	/// Arrows only point in the lesson. Space or Return picks what they point at, and Return on the pick goes on.
	@Test func theLessonIsPlayedFromTheKeyboard() async throws {
		let lesson = BudgetLesson()
		let window = TakeoverWindow { LessonReplayView(lesson: lesson, close: {}) }
		defer { window.close() }
		#expect(await window.until { lesson.start != nil && window.window.firstResponder !== window.window })
		await window.settle(0.3)
		let options = lesson.options
		await window.press(.down)
		#expect(lesson.choice == nil, "pointing isn't picking")
		await window.press(.space)
		#expect(await window.until { lesson.choice == options[1] })
		await window.press(.down)
		await window.pressNow(.return)
		#expect(await window.until { lesson.choice == options[2] }, "Return picks the tile it points at and not Next")
		#expect(lesson.isFirstStep)
		await window.settle(0.3)
		await window.press(.return)
		#expect(await window.until { !lesson.isFirstStep }, "Return again goes on")
	}

	@Test func clickingTheAnswerAlreadyChosenMakesReturnGoOn() async throws {
		let lesson = BudgetLesson()
		let window = TakeoverWindow(size: CGSize(width: 1000, height: 1100)) { LessonReplayView(lesson: lesson, close: {}) }
		defer { window.close() }
		#expect(await window.until { lesson.start != nil && window.window.firstResponder !== window.window })
		await window.settle(0.3)
		let first = lesson.options[0]
		let tile = CGPoint(x: 500, y: 438)
		window.click(tile)
		try #require(await window.until { lesson.choice == first }, "the click lands on the first answer")
		await window.settle(0.3)
		await window.press(.down)
		window.click(tile)
		await window.settle(0.2)
		await window.press(.return)
		#expect(await window.until(10) { !lesson.isFirstStep }, "the arrow's tile is forgotten")
		#expect(lesson.choices[.payday] == first)
	}

	/// VoiceOver presses the tile without a click, so no gesture sees it.
	@Test func pressingTheAnswerAlreadyChosenWithVoiceOverMakesReturnGoOn() async throws {
		let lesson = BudgetLesson()
		let window = TakeoverWindow(size: CGSize(width: 1000, height: 1100)) { LessonReplayView(lesson: lesson, close: {}) }
		defer { window.close() }
		#expect(await window.until { lesson.start != nil && window.window.firstResponder !== window.window })
		await window.settle(0.3)
		let first = lesson.options[0]
		let tile = "onboarding.lesson.choice.\(first.rawValue)"
		try await ConfirmButtonPressTests.press(tile, in: window)
		try #require(await window.until { lesson.choice == first })
		await window.settle(0.3)
		await window.press(.down)
		try await ConfirmButtonPressTests.press(tile, in: window)
		await window.settle(0.2)
		await window.press(.return)
		#expect(await window.until(10) { !lesson.isFirstStep }, "the arrow's tile is forgotten")
		#expect(lesson.choices[.payday] == first)
	}

	@Test func voiceOverHearsEachNewStepAndWhatAChoiceDid() async throws {
		let lesson = BudgetLesson()
		await lesson.begin()
		#expect(LessonView.spoken(lesson, isNewStep: false) == nil)
		await lesson.pick(.untilPayday)
		let picked = try #require(LessonView.spoken(lesson, isNewStep: false))
		#expect(picked.hasPrefix("All ") && picked.contains("Groceries $280.00."), "\(picked)")
		await lesson.next()
		let arrived = try #require(LessonView.spoken(lesson, isNewStep: true))
		#expect(arrived.hasPrefix("The electric bill is here. Rent went out on the 3rd."), "\(arrived)")
		await lesson.pick(.billFromSavings)
		await lesson.back()
		let returned = try #require(LessonView.spoken(lesson, isNewStep: true))
		#expect(returned.hasPrefix(LessonWords.headline(.payday)) && returned.contains(picked), "going back says the choice made there")
	}

	/// The sample's To Budget and envelopes are the money in its accounts, as a real budget's would be.
	@Test func theSampleAddsUp() {
		let accounts = SampleBudget.accounts.reduce(0) { $0 + $1.balance }
		#expect(SampleBudget.toBudget + SampleBudget.envelopes.reduce(0) { $0 + $1.available } == accounts)
		#expect(OnboardingWords.Sample.envelopes.count == SampleBudget.envelopes.count)
		#expect(OnboardingWords.Sample.payees.count == SampleBudget.amounts.count)
	}

	private func render(_ view: some View, at size: CGSize, named name: String) async throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).frame(width: size.width, height: size.height))
			let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(1200))
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			try #require(bitmap.representation(using: .png, properties: [:])).write(to: Self.output.appending(path: "\(name)-\(Int(size.width))-\(suffix).png"))
		}
	}
}
