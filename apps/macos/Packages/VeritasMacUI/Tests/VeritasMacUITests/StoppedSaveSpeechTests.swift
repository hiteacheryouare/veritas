import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// VoiceOver hears what stopped a press, because the press did nothing else.
@MainActor
@Suite(.serialized, .processGlobals)
struct StoppedSaveSpeechTests {
	private typealias Press = ConfirmButtonPressTests
	private typealias J = TakeoverJourneyTests

	@MainActor
	private final class Heard {
		var lines: [String] = []
	}

	private func listening(_ body: (Heard) async throws -> Void) async throws {
		let heard = Heard(), post = SelectionSpeech.post
		SelectionSpeech.post = { heard.lines.append($0) }
		defer { SelectionSpeech.post = post }
		try await body(heard)
	}

	@Test func aPaymentThatTurnsOutToPayOffTheLoan() async throws {
		try await listening { heard in
			try await InterestScreens.on {
				try await PinnedClock.hold { clock in
					let (workspace, pay) = try await InterestScreens.moveCountedTwice()
					pay.interestCategoryID = "interest"
					pay.interest.type("0")
					await pay.refreshPreview()
					try #require(pay.canSave && pay.loan?.problem == nil)
					let window = TakeoverWindow { PresentedOnce(size: .medium) { MoveMoneySheet(model: pay) } }
					defer { window.close() }
					_ = try await Press.enabled("moveMoney.save", in: window)
					await window.settle(0.6)
					let steps = workspace.stepCount
					clock.moveOn()
					pay.typeAmount("900,000.00")
					try #require(window.keyDown(.return, at: clock.now))
					_ = try await Press.find("moveMoney.loanProblem", in: window)
					let problem = try #require(pay.loan?.problem)
					let line = pay.loanProblem(problem)
					#expect(await window.until(10) { heard.lines.contains { $0.contains(line) } }, "\(heard.lines)")
					#expect(workspace.stepCount == steps && window.center.entries.count == 1)

					clock.moveOn()
					await clock.press(.return, in: window)
					#expect(await window.until(20) { window.center.entries.isEmpty && workspace.stepCount == steps + 1 }, "a Return of its own saves")
				}
			}
		}
	}

	/// The suggestion was drawn for the budget as it was, and Approve finds it says something else now.
	@Test func aSuggestionThatChangedSinceItWasDrawn() async throws {
		try await listening { heard in
			try await withAllFeaturesBudget { workspace in
				try await PinnedClock.hold { clock in
					try #require(await workspace.change { try await $0.importProposal(text: try await ConfirmedItemTests.reply(for: workspace), source: .paste) } != nil)
					let model = ProposalsModel(workspace: workspace, pasteboard: SystemPasteboard())
					await model.load()
					let id = try #require(model.waiting.first?.suggestions.first { $0.card.changeId == "c0" }?.id)
					let window = TakeoverWindow(size: CGSize(width: 1000, height: 1400)) { MagicMoneyScreen(workspace: workspace, model: model) }
					defer { window.close() }
					let approve = try await Press.enabled("suggestion.approve.c0", in: window)
					clock.moveOn()
					// Changed behind the page's back, so the card still shows the figures from before.
					let session = try #require(await workspace.report { $0 } ?? nil)
					try await session.perform(.setBudget(month: Month(year: 2026, month: 11), categoryId: J.groceries, amount: 11_100))
					_ = approve.perform(NSSelectorFromString("accessibilityPerformPress"))
					try #require(await window.until(20) { model.changedNotices[id] != nil || model.confirming.contains(id) }, "it's another suggestion now")
					let line = try #require(model.changedNotices[id] ?? model.linesToRead(on: [id]).newLines(since: LinesToRead()).first)
					#expect(await window.until(10) { heard.lines.contains { $0.contains(line) } }, "\(heard.lines)")
					#expect(model.waiting.flatMap(\.suggestions).contains { $0.id == id }, "nothing was approved")
				}
			}
		}
	}

	/// The spinner shows once a save takes long enough to notice, and leaving meanwhile saves nothing.
	@Test func aSaveThatTakesAWhileShowsItAndCanBeLeft() async throws {
		try await InterestScreens.on {
			let press = SlowSave()
			let window = TakeoverWindow { PresentedOnce(size: .small) { SlowSheet(save: press) } }
			defer { window.close() }
			_ = try await Press.enabled("slow.save", in: window)
			await window.settle(0.6)
			try #require(window.keyDown(.return))
			#expect(await window.until(5) { Press.element("slow.save", in: window.host).map(Press.isEnabled) == false }, "the button shows it's busy")
			try #require(window.keyDown(.escape))
			#expect(await window.until(10) { window.center.entries.isEmpty })
			press.finish()
			await window.settle(0.6)
			#expect(press.writes == 0, "leaving took the press back")
		}
	}

	@MainActor
	private final class SlowSave {
		var writes = 0
		private var waiting: CheckedContinuation<Void, Never>?

		func run(_ read: LinesToRead) async -> Bool {
			await withCheckedContinuation { waiting = $0 }
			guard !LinesToRead().stops(read) else { return false }
			writes += 1
			return true
		}

		func finish() {
			waiting?.resume()
			waiting = nil
		}
	}

	private struct SlowSheet: View {
		let save: SlowSave
		@State private var press = SavePress()
		@Environment(\.dismissTakeover) private var dismiss

		var body: some View {
			TakeoverDialog("Slow") {
				Text("Something to save")
			} footer: {
				Button("Cancel", role: .cancel) { dismiss() }
				SaveButton("Save", press: press) {
					$press.save("Save", lines: { LinesToRead() }, by: save.run) { _ in dismiss() }
				}
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("slow.save")
			}
			.readsBeforeSaving(LinesToRead(), $press)
		}
	}
}
