import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The time `OpeningPress` reads, held still, so how busy the Mac is and its double-click speed don't matter.
@MainActor
final class PinnedClock {
	private let real = OpeningPress.clock
	private(set) var now = ProcessInfo.processInfo.systemUptime

	private init() {}

	static func hold(_ body: (PinnedClock) async throws -> Void) async rethrows {
		let clock = PinnedClock()
		OpeningPress.clock = { clock.now }
		defer { OpeningPress.clock = clock.real }
		try await body(clock)
	}

	/// Long enough that the next press is one of its own.
	func moveOn() { now += 10 }

	/// Presses a key once a button takes it.
	func press(_ key: TakeoverWindow.Key, in window: TakeoverWindow) async {
		_ = await window.until { window.keyDown(key, at: now) }
		await window.settle()
	}

	/// The same key again, as a quick second press or one still held.
	func pressAgain(_ key: TakeoverWindow.Key, in window: TakeoverWindow) async {
		for isHeld in [false, true, true] {
			window.keyDown(key, isRepeat: isHeld, at: now)
			await window.settle(0.1)
		}
	}

	/// A key on one button of the window, whichever one Return is for.
	func press(on identifier: String, in window: TakeoverWindow) async throws {
		let button = try await ConfirmButtonPressTests.enabled(identifier, in: window)
		let key = NSEvent.keyEvent(
			with: .keyDown, location: .zero, modifierFlags: [], timestamp: now, windowNumber: window.window.windowNumber, context: nil,
			characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
		)
		NSApp.setValue(key, forKey: "currentEvent")
		_ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
		NSApp.setValue(nil, forKey: "currentEvent")
		await window.settle()
	}

	/// A key on a popover's button. A popover is a window of its own, so the press is made there with the key as the current event.
	func press(_ pressed: TakeoverWindow.Key = .return, on identifier: String, inPopoverOf window: TakeoverWindow) async throws {
		var button: NSObject?
		try #require(await window.until {
			button = ConfirmButtonPressTests.inPopover(identifier, of: window)
			return button.map(ConfirmButtonPressTests.isEnabled) == true
		}, "\(identifier) is in the popover")
		let key = NSEvent.keyEvent(
			with: .keyDown, location: .zero, modifierFlags: [], timestamp: now, windowNumber: window.window.windowNumber, context: nil,
			characters: pressed.characters, charactersIgnoringModifiers: pressed.characters, isARepeat: false, keyCode: pressed.code
		)
		NSApp.setValue(key, forKey: "currentEvent")
		_ = button?.perform(NSSelectorFromString("accessibilityPerformPress"))
		NSApp.setValue(nil, forKey: "currentEvent")
		await window.settle()
	}
}

/// A quick second Return never answers something that has only just appeared.
@MainActor
@Suite(.serialized, .processGlobals)
struct InterestSecondPressTests {
	private typealias Press = ConfirmButtonPressTests
	private static let october = LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 4_000)

	private func store(_ workspace: WorkspaceModel) async throws -> StubInterest {
		try #require(await workspace.report { ($0 as? StubSession)?.interestStore } ?? nil)
	}

	@Test func aSecondReturnNeverSavesPastTheUnpaidWarning() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.plain)
				let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
				await model.load()
				model.unpaid.type("50.00")
				await model.refreshPreview()
				let steps = workspace.stepCount
				let window = TakeoverWindow { PresentedOnce(size: .small) { LoanDetailsSheet(model: model) {} } }
				defer { window.close() }
				_ = try await Press.enabled("loan.save", in: window)
				// On a slow Mac the line has come up by itself by now, and then a first Return would answer it.
				if model.unpaidLower == nil {
					clock.moveOn()
					await clock.press(.return, in: window)
				}
				_ = try await Press.find("loan.unpaidLower", in: window)
				#expect(await window.until { Press.element("loan.unpaid", in: window.host) != nil }, "More Options opens, so the figure it's about is there")

				await clock.pressAgain(.return, in: window)
				#expect(window.center.entries.count == 1 && workspace.stepCount == steps, "nobody has read the warning yet")

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { window.center.entries.isEmpty } && workspace.stepCount == steps + 1, "a Return of its own saves")
			}
		}
	}

	/// On a busy Mac a Return can land just after the warning is known or just before, and it isn't drawn either way.
	@Test(arguments: [true, false]) func aReturnBeforeTheUnpaidWarningIsDrawnNeverSavesPastIt(isKnown: Bool) async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.plain)
				let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
				await model.load()
				let steps = workspace.stepCount
				let window = TakeoverWindow { PresentedOnce(size: .small) { LoanDetailsSheet(model: model) {} } }
				defer { window.close() }
				_ = try await Press.enabled("loan.save", in: window)
				// The sheet settles the figure itself half a second after typing stops, which a slow read can outlast.
				for _ in 0..<20 {
					model.unpaid.type("56.49")
					await model.settleUnpaid()
					await window.settle(0.6)
					model.unpaid.type("50.00")
					await model.refreshPreview()
					if model.unpaidLower == nil { break }
				}
				try #require(model.unpaidLower == nil)
				clock.moveOn()
				// It's read already, so nothing is drawn or saved between these.
				if isKnown { await model.settleUnpaid() }
				try #require((model.unpaidLower != nil) == isKnown)
				try #require(window.keyDown(.return, at: clock.now))
				if !isKnown { await model.settleUnpaid() }
				try #require(model.unpaidLower != nil)
				await window.settle(0.5)
				#expect(window.center.entries.count == 1 && workspace.stepCount == steps, "nobody has seen the warning yet")
				_ = try await Press.find("loan.unpaidLower", in: window)

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { window.center.entries.isEmpty } && workspace.stepCount == steps + 1, "a Return of its own saves")
			}
		}
	}

	/// Leaving saves nothing, so there is nothing to read before it.
	@Test func escapeNeverWaitsForAWarningOrAFoundRate() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.plain)
				let model = LoanDetailsModel(workspace: workspace, accountID: "carloan", accountName: "Car loan")
				await model.load()
				model.paymentDay = 20
				await model.refreshPreview()
				let steps = workspace.stepCount
				let window = TakeoverWindow { PresentedOnce(size: .small) { LoanDetailsSheet(model: model) {} } }
				defer { window.close() }
				try await Press.press("loan.save", in: window)
				try await Press.press("changes.back", in: window)
				try #require(await window.until { window.center.entries.count == 1 && model.review == nil })
				await window.settle(0.5)

				clock.moveOn()
				model.unpaid.type("50.00")
				_ = try await Press.find("loan.unpaidLower", in: window)
				await clock.press(.escape, in: window)
				#expect(await window.until { window.center.entries.isEmpty } && workspace.stepCount == steps)
			}
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.balanceDue)
				let finding = await InterestScreens.page(workspace, "savings").interest?.finding
				let model = FindRateModel(workspace: workspace, accountID: "savings", accountName: "Savings", isLoan: false, balance: 842_000, finding: finding)
				model.balance.type("8,451.23")
				await model.fillInterest()
				let window = TakeoverWindow { PresentedOnce(size: .small) { FindRateSheet(model: model, chooseEnvelope: { _ in }) {} } }
				defer { window.close() }
				_ = try await Press.enabled("find.workOut", in: window)
				await clock.press(.return, in: window)
				_ = try await Press.enabled("find.use", in: window)
				await clock.press(.escape, in: window)
				#expect(await window.until { window.center.entries.isEmpty })
			}
		}
	}

	@Test func escapeLeavesAStretchWhoseOverlapJustShowed() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let (model, window) = try await reviewingAStretch()
				defer { window.close() }
				try await store(model.workspace).overlap = InterestScreens.overlap
				try await Press.press("changes.back", in: window)
				try #require(await window.until(10) { Press.inPopover("popover.stretch", of: window) != nil })
				let steps = model.workspace.stepCount
				clock.moveOn()
				try await clock.press(on: "stretch.confirm", inPopoverOf: window)
				try #require(await window.until { Press.inPopover("stretch.overlap", of: window) != nil })
				try await clock.press(.escape, on: "stretch.cancel", inPopoverOf: window)
				#expect(await window.until { Press.popovers(of: window).isEmpty } && model.workspace.stepCount == steps)
			}
		}
	}

	@Test func backLeavesAListOfChangesThatWasJustRefused() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let review = try await InterestScreens.refusedReview(alreadyRefused: false)
				let window = TakeoverWindow { PresentedOnce(size: .medium) { InterestChangesSheet(review: review) {} } }
				defer { window.close() }
				_ = try await Press.enabled("changes.save", in: window)
				clock.moveOn()
				await clock.press(.return, in: window)
				_ = try await Press.find("changes.problem", in: window)
				await clock.press(.escape, in: window)
				#expect(await window.until { window.center.entries.isEmpty })
			}
		}
	}

	@Test func aSecondReturnNeverUsesTheRateItJustFound() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.balanceDue)
				try await store(workspace).onlyAdds = Self.october
				let finding = await InterestScreens.page(workspace, "savings").interest?.finding
				let model = FindRateModel(workspace: workspace, accountID: "savings", accountName: "Savings", isLoan: false, balance: 842_000, finding: finding)
				model.balance.type("8,451.23")
				await model.fillInterest()
				let steps = workspace.stepCount
				let window = TakeoverWindow { PresentedOnce(size: .small) { FindRateSheet(model: model, chooseEnvelope: { _ in }) {} } }
				defer { window.close() }
				_ = try await Press.enabled("find.workOut", in: window)
				await clock.press(.return, in: window)
				_ = try await Press.enabled("find.use", in: window)
				let line = Press.spoken(in: try await Press.find("find.adds", in: window)).joined()
				#expect(line == "Using this rate adds an interest entry of 40.00 on Oct 31.")

				await clock.pressAgain(.return, in: window)
				#expect(window.center.entries.count == 1 && workspace.stepCount == steps, "nobody has read the rate yet")

				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { window.center.entries.isEmpty } && workspace.stepCount == steps + 1, "a Return of its own uses it")
			}
		}
	}

	/// All Rates with a stretch whose new dates were just read in the list of changes.
	private func reviewingAStretch() async throws -> (InterestRatesModel, TakeoverWindow) {
		let workspace = try await InterestScreens.workspace(.notPaying)
		let model = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: "Car loan", isLoan: true, canForgive: true)
		await model.load()
		let editor = model.edit(try #require(model.rates?.stretches.first))
		editor.from = try #require(CivilDate.date("2026-03-01"))
		try #require(await model.save(editor) && model.review != nil)
		return (model, TakeoverWindow { PresentedOnce(size: .medium) { InterestRatesSheet(model: model) } })
	}

	@Test func backReopensTheStretchWithTheDatesTyped() async throws {
		try await InterestScreens.on {
			let (model, window) = try await reviewingAStretch()
			defer { window.close() }
			try await Press.press("changes.back", in: window)
			#expect(await window.until(10) { Press.inPopover("popover.stretch", of: window) != nil }, "the stretch is open again")
			let opened = try #require(Press.popovers(of: window).first).frame
			await window.settle(0.6)
			let stays = try #require(Press.popovers(of: window).first).frame
			#expect(abs(opened.minX - stays.minX) <= 1 && abs(opened.minY - stays.minY) <= 1, "it opens where it stays: \(opened) \(stays)")
			#expect(model.review == nil && window.center.entries.count == 1)
			let dates = Press.popovers(of: window).compactMap(\.contentView).flatMap { TakeoverWindow.views(in: $0, of: NSDatePicker.self) }.map { CivilDate.text($0.dateValue) }
			#expect(dates.contains("2026-03-01"), "\(dates)")
		}
	}

	@Test func aSecondReturnNeverAnswersTheOverlapItJustShowed() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let (model, window) = try await reviewingAStretch()
				defer { window.close() }
				let store = try await store(model.workspace)
				store.overlap = InterestScreens.overlap
				store.onlyAdds = Self.october
				try await Press.press("changes.back", in: window)
				try #require(await window.until(10) { Press.inPopover("stretch.adds", of: window) != nil }, "the line under the dates is read first")
				let steps = model.workspace.stepCount
				clock.moveOn()
				try await clock.press(on: "stretch.confirm", inPopoverOf: window)
				try await clock.press(on: "stretch.use", inPopoverOf: window)
				#expect(Press.inPopover("stretch.overlap", of: window) != nil && model.workspace.stepCount == steps, "nobody has read the warning yet")

				clock.moveOn()
				try await clock.press(on: "stretch.use", inPopoverOf: window)
				#expect(await window.until { Press.popovers(of: window).isEmpty } && model.workspace.stepCount == steps + 1, "a Return of its own saves")
			}
		}
	}

	@Test func keepingPaymentsWholeIsConfirmedAndAskedAgainWhenItChanged() async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let workspace = try await InterestScreens.workspace(.whole), store = try await store(workspace)
				store.onlyAdds = Self.october
				let model = await InterestScreens.page(workspace, "carloan"), whole = try #require(model.loan?.wholePayment)
				let window = TakeoverWindow { AccountNeedsYou(model: model, open: { _ in }).padding(Spacing.s5) }
				defer { window.close() }
				_ = try await Press.find("interest.whole", in: window)
				let steps = workspace.stepCount
				await model.answers.askToKeepWhole(whole, in: "carloan")
				_ = try await Press.find("takeover.confirm", in: window)
				let said = Press.spoken(in: window.host)
				#expect(said.contains(model.words.asksToKeepWhole(try #require(model.answers.keeping))), "\(said)")
				#expect(said.contains { $0.hasPrefix("This adds an interest entry of 40.00 on Oct 31. We'll add this loan's interest") }, "\(said)")
				await clock.pressAgain(.return, in: window)
				#expect(window.center.entries.count == 1 && workspace.stepCount == steps, "the Return that chose it never confirms it")

				store.onlyAdds?.total = 5_000
				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { Press.spoken(in: window.host).contains { $0.hasPrefix(InterestWords.changedBeforeAdding) && $0.contains("50.00") } }, "it asks again with the new figure")
				await clock.pressAgain(.return, in: window)
				#expect(window.center.entries.count == 1 && workspace.stepCount == steps, "a second Return never agrees to the new figure")

				await window.settle(1.2)
				clock.moveOn()
				await clock.press(.return, in: window)
				#expect(await window.until { window.center.entries.isEmpty && model.loan?.wholePayment == nil } && workspace.stepCount == steps + 1)
			}
		}
	}

	/// The figures it goes with are new, so the message comes before them and nobody has to scroll to it.
	@Test func aRefusedSaveSaysSoAboveTheNewFigures() async throws {
		try await InterestScreens.on {
			let review = try await InterestScreens.refusedReview(alreadyRefused: false)
			let window = TakeoverWindow(size: WorkspaceWindow.minimumSize) { PresentedOnce(size: .medium) { InterestChangesSheet(review: review) {} } }
			defer { window.close() }
			_ = try await Press.find("changes.net", in: window)
			let scroll = try #require(window.scrollViews().max { $0.frame.height < $1.frame.height })
			try #require((scroll.documentView?.frame.height ?? 0) > scroll.contentSize.height * 2)
			await window.settle(0.5)
			await window.press(.end)
			try #require(await window.until(10) { scroll.contentView.bounds.minY > 0 })

			try await Press.press("changes.save", in: window)
			_ = try await Press.find("changes.problem", in: window)
			#expect(await window.until(10) { scroll.contentView.bounds.minY <= Spacing.s5 }, "it scrolls to the message")
			let problem = try await window.middle(of: "changes.problem"), net = try await window.middle(of: "changes.net")
			#expect(problem.y < net.y)
		}
	}
}
