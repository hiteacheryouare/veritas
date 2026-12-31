import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// The page width a 1392-point window leaves beside the sidebar.
@MainActor
enum PagePictures {
	static let width = ScreenPicture.size.width - Size.sidebar - 1

	nonisolated static let all: [WebsitePicture] = [
		WebsitePicture(name: "budget", appearances: [.light, .dark]) {
			try await PictureHousehold.open { workspace in
				let screen = BudgetScreenModel(workspace: workspace, month: PictureHousehold.month)
				await screen.load()
				let window = Picture.stage(CGSize(width: width, height: 1_000), identities: workspace.identities) {
					BudgetScreen(workspace: workspace, screen: screen)
				}
				defer { window.close() }
				try await Picture.take("budget", [.light, .dark], in: window)
			}
		},
		WebsitePicture(name: "goals", appearances: [.light, .dark]) {
			try await PictureHousehold.open { workspace in
				let goals = GoalsScreenModel(workspace: workspace)
				await goals.load()
				goals.showArchive(true)
				let window = Picture.stage(CGSize(width: width, height: 680), identities: workspace.identities) {
					GoalsScreen(workspace: workspace, goals: goals)
				}
				defer { window.close() }
				try await Picture.take("goals", [.light, .dark], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 390)))
			}
		},
		WebsitePicture(name: "goal-reached", appearances: [.light]) {
			try await PictureHousehold.open { workspace in
				let goals = GoalsScreenModel(workspace: workspace)
				await goals.load()
				let laptop = try #require(goals.open.first { $0.name == "New Laptop" })
				try #require(await goals.retarget(laptop, target: laptop.available, date: nil))
				goals.focus(laptop.id)
				let window = Picture.stage(CGSize(width: width, height: 680), identities: workspace.identities) {
					GoalsScreen(workspace: workspace, goals: goals)
				}
				defer { window.close() }
				try await Picture.take("goal-reached", [.light], in: window, crop: .rect(CGRect(x: 0, y: 0, width: 580, height: 285)))
			}
		},
		WebsitePicture(name: "statements", appearances: [.light, .dark], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let statements = StatementsModel(workspace: workspace, today: PictureHousehold.today)
				await statements.load()
				try #require(statements.document != nil, "the balance sheet loads")
				let window = Picture.stage(CGSize(width: width, height: 1_500), identities: workspace.identities) {
					StatementsScreen(workspace: workspace, model: statements)
				}
				defer { window.close() }
				try await Picture.take("statements", [.light, .dark], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 1_140)))
			}
		},
		WebsitePicture(name: "forecast", appearances: [.light, .dark]) {
			try await PictureHousehold.open { workspace in
				let forecast = ForecastModel(workspace: workspace, today: { PictureHousehold.today })
				await forecast.load()
				try #require(forecast.horizon == 12 && forecast.selected != nil && !forecast.goalRows.isEmpty, "a year ahead, with the goals")
				let window = Picture.stage(CGSize(width: width, height: 1_300), identities: workspace.identities) {
					ForecastScreen(workspace: workspace, model: forecast)
				}
				defer { window.close() }
				try await Picture.take("forecast", [.light, .dark], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 840)))
			}
		},
		WebsitePicture(name: "wrapped-story", appearances: [.dark]) {
			try await wrapped { workspace, model in
				let biggest = try #require(model.moments.firstIndex { $0.kind == .shape }, "the year has a biggest month")
				model.show(biggest)
				let window = Picture.stage(ScreenPicture.size, identities: workspace.identities) { WrappedStoryView(workspace: workspace, model: model) }
				defer { window.close() }
				try await Picture.take("wrapped-story", [.dark], in: window)
			}
		},
		WebsitePicture(name: "wrapped-wall", appearances: [.dark]) {
			try await wrapped { workspace, model in
				model.showWall()
				model.hidesAmounts = true
				let window = Picture.stage(ScreenPicture.size, identities: workspace.identities) { WrappedStoryView(workspace: workspace, model: model) }
				defer { window.close() }
				try await Picture.take("wrapped-wall", [.dark], in: window)
			}
		},
		WebsitePicture(name: "wrapped-pdf", appearances: [.light]) {
			try await wrapped { _, model in
				let choice = WrappedPDFChoice()
				choice.showsAmounts = true
				let story = try #require(model.pdfStory(choice))
				let pdf = try #require(WrappedExport.pdf(story.moments, credit: story.credit))
				try Picture.write(Picture.pages(pdf, [0, 1, 2, -1], height: 360), named: "wrapped-pdf", .light)
			}
		},
		WebsitePicture(name: "tax-pdf", appearances: [.light]) {
			try await PictureHousehold.open { workspace in
				let tax = TaxSummaryModel(workspace: workspace, thisYear: 2026)
				await tax.load()
				let pdf = TaxPDF.data(try #require(tax.document, "the household has a tax summary"))
				try Picture.write(Picture.pages(pdf, [0, 1, -1], height: 360), named: "tax-pdf", .light)
			}
		}
	]

	nonisolated static let accounts: [WebsitePicture] = [
		WebsitePicture(name: "magic-money-suggestions", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let model = ProposalsModel(workspace: workspace, pasteboard: CopiedReply(copied: try await reply(to: workspace)))
				await model.paste()
				try #require(model.problem == nil, "the reply reads: \(model.problem ?? "")")
				try #require(model.waiting.flatMap(\.suggestions).count == 2, "two suggestions wait")
				let window = Picture.stage(CGSize(width: width, height: 1_600), identities: workspace.identities) {
					MagicMoneyScreen(workspace: workspace, model: model)
				}
				defer { window.close() }
				try await Picture.take("magic-money-suggestions", [.light], in: window, crop: .element("magicMoney.suggestions", margin: Spacing.s4))
			}
		},
		WebsitePicture(name: "import-actual", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open(asImported: true) { workspace in
				let flow = try #require(workspace.onboarding)
				try #require(flow.step == .upgrade, "the household has something to set up")
				let window = try await upgradePage(flow)
				defer { window.close() }
				try await Picture.take("import-actual", [.light], in: window)
			}
		},
		WebsitePicture(name: "onboarding-envelopes", appearances: [.light], drawsOnScreen: true) {
			try await newBudget(at: .envelopes, named: "onboarding-envelopes") { _ in }
		},
		WebsitePicture(name: "onboarding-assign", appearances: [.light], drawsOnScreen: true) {
			try await newBudget(at: .assign, named: "onboarding-assign") { flow in
				let assign = try #require(flow.assign, "the assign step has its envelopes")
				for (name, amount) in [("Rent", "1,650.00"), ("Groceries", "400.00"), ("Fuel and Transit", "150.00")] {
					let row = try #require(assign.rows.first { $0.name == name }, "\(name) is picked")
					assign.edit(row.id, text: amount)
					try #require(await assign.commit(row.id), "\(name) takes \(amount)")
				}
			}
		},
		WebsitePicture(name: "budget-months", appearances: [.light, .dark]) {
			try await PictureHousehold.open { workspace in
				workspace.chooseMonthCount(3)
				let screen = BudgetScreenModel(workspace: workspace, month: PictureHousehold.month)
				await screen.fit(MonthsLayout.fitting(pageWidth: width))
				await screen.open()
				let window = Picture.stage(CGSize(width: width, height: 1_000), identities: workspace.identities) {
					BudgetScreen(workspace: workspace, screen: screen)
				}
				defer { window.close() }
				try await Picture.take("budget-months", [.light, .dark], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 700)))
			}
		},
		WebsitePicture(name: "register", appearances: [.light, .dark]) {
			try await PictureHousehold.open { workspace in
				let checking = try await PictureHousehold.account("Checking", in: workspace)
				let register = RegisterModel(workspace: workspace, scope: .account(accountId: checking))
				let window = Picture.stage(CGSize(width: width, height: 1_000), identities: workspace.identities) {
					AccountRegisterScreen(workspace: workspace, accountID: checking, register: register)
				}
				defer { window.close() }
				try await Picture.take("register", [.light, .dark], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 760)))
			}
		},
		WebsitePicture(name: "reconcile", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let checking = try await PictureHousehold.account("Checking", in: workspace)
				let probe = ReconcileModel(workspace: workspace, accountID: checking)
				await probe.check(1)
				let cleared = try #require(probe.result).cleared
				let reconcile = ReconcileModel(workspace: workspace, accountID: checking)
				await reconcile.check(cleared)
				try #require(reconcile.isBalanced)
				let window = Picture.stage(CGSize(width: width, height: 1_000), identities: workspace.identities) {
					AccountRegisterScreen(workspace: workspace, accountID: checking, reconcile: reconcile)
				}
				defer { window.close() }
				try await Picture.take("reconcile", [.light], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 585)))
			}
		},
		WebsitePicture(name: "savings-interest-waiting", appearances: [.light, .dark]) {
			try await PictureHousehold.open { workspace in
				let savings = try await PictureHousehold.account("Savings", in: workspace)
				let window = Picture.stage(CGSize(width: width, height: 1_000), identities: workspace.identities) {
					AccountRegisterScreen(workspace: workspace, accountID: savings)
				}
				defer { window.close() }
				try await Picture.take("savings-interest-waiting", [.light, .dark], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 616)))
			}
		},
		WebsitePicture(name: "what-ifs", appearances: [.light]) {
			try await PictureHousehold.open { workspace in
				let checking = try await PictureHousehold.account("Checking", in: workspace)
				let japan = try await PictureHousehold.envelope("Japan Trip", in: workspace)
				let today: @Sendable () -> String = { PictureHousehold.today }
				let whatIfs = WhatIfsModel(workspace: workspace, today: today)
				await whatIfs.load()
				let trip = NewWhatIf(model: whatIfs)
				trip.name = "Japan in September"
				_ = try #require(await trip.save(.oneTime(date: "2027-09-20", accountId: checking, categoryId: japan, amount: -1_500_000)))
				let raise = NewWhatIf(model: whatIfs)
				raise.name = "Raise from February"
				_ = try #require(await raise.save(.incomeChange(accountId: checking, categoryId: nil, change: .percent(percentBp: 500), startMonth: Month(year: 2027, month: 2), endMonth: nil)))
				let forecast = ForecastModel(workspace: workspace, today: today)
				await forecast.load()
				try #require(forecast.projections.count == 3, "the baseline and both what-ifs")
				let window = Picture.stage(CGSize(width: width, height: 1_300), identities: workspace.identities) {
					ForecastScreen(workspace: workspace, model: forecast)
				}
				defer { window.close() }
				try await Picture.take("what-ifs", [.light], in: window, crop: .rect(CGRect(x: 0, y: 0, width: width, height: 740)))
			}
		},
		WebsitePicture(name: "cover-overspending", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				try await coverPopover(of: try await PictureHousehold.envelope("Dining Out", in: workspace), in: workspace)
			}
		},
		WebsitePicture(name: "magic-money-connect", appearances: [.light], drawsOnScreen: true) {
			try await PictureHousehold.open { workspace in
				let bridge = try #require(workspace.bridge)
				await bridge.turnOn()
				try #require(bridge.isOn, "access for AI apps is on")
				let window = Picture.stage(CGSize(width: width, height: 1_100), identities: workspace.identities) {
					MagicMoneyScreen(workspace: workspace)
				}
				defer { window.close() }
				try await Picture.take("magic-money-connect", [.light], in: window, crop: .element("magicMoney.connect", margin: Spacing.s4))
				await bridge.turnOff()
			}
		}
	]

	/// The app's window with Cover open from an overspent envelope, cut to the popover and its row.
	private static func coverPopover(of envelope: String, in workspace: WorkspaceModel) async throws {
		let suite = TestDefaults.suite("veritas-website-cover")
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		workspace.go(to: .screen(.budget))
		let stage = ScreenPicture.Stage(workspace, appearance: .light, defaults: defaults)
		defer { stage.close() }
		try await ScreenPicture.bringForward(stage.window)
		try await stage.settle()
		let figure = try #require(try await stage.element("envelope.\(envelope).cover"), "the envelope is overspent")
		_ = figure.perform(NSSelectorFromString("accessibilityPerformPress"))
		func opened() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.parent === stage.window } }
		for _ in 0..<100 where opened() == nil { try await Task.sleep(for: .milliseconds(50)) }
		let popover = try #require(opened(), "Cover opens")
		popover.makeKey()
		popover.makeFirstResponder(nil)
		try await stage.rest()

		let content = try #require(stage.window.contentView)
		let row = try Picture.frame(of: "envelope.\(envelope)", in: content)
		let frame = popover.frame
		try #require(content.bounds.contains(row), "the overspent row is on screen")
		let over = CGRect(x: frame.minX - stage.window.frame.minX, y: stage.window.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
		let bitmap = try await ScreenPicture.captureWithPopovers(stage.window)
		let cut = row.union(over).insetBy(dx: -Spacing.s3, dy: -Spacing.s3).intersection(content.bounds)
		try Picture.write(try ScreenPicture.crop(bitmap, to: cut), named: "cover-overspending", .light)
	}

	private struct CopiedReply: TextPasteboard {
		let copied: String

		func copy(_: String) {}
		func text() -> String? { copied }
	}

	/// An AI app's whole reply, as it would be copied from its chat.
	private static func reply(to workspace: WorkspaceModel) async throws -> String {
		let asOf = "\(PictureHousehold.today)T09:00:00Z"
		let export = try #require(try await workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: PictureHousehold.today, asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		let budget = try #require(snapshot["budgetId"] as? String)
		let groceries = try await PictureHousehold.envelope("Groceries", in: workspace)
		let repairs = try await PictureHousehold.envelope("Home Repairs", in: workspace)
		return """
		Here are two changes for December.

		```json
		{
		  "format": "veritas.proposal",
		  "version": 1,
		  "basedOn": { "budgetId": "\(budget)", "asOf": "\(asOf)" },
		  "title": "Groceries and Home Repairs",
		  "changes": [
		    { "id": "c1", "op": "budget.set", "month": "2026-12", "category": { "categoryId": "\(groceries)", "name": "Groceries" }, "amount": "600.00", "expect": { "budgeted": "560.00" }, "reason": "Holiday meals usually push grocery costs up over the rest of December." },
		    { "id": "c2", "op": "budget.move", "month": "2026-12", "from": { "categoryId": "\(repairs)", "name": "Home Repairs" }, "to": { "toBudget": true }, "amount": "100.00", "expect": { "fromAvailable": "1500.00" }, "reason": "Home Repairs already has $1,500.00 set aside, so it can spare $100.00 this month." }
		  ]
		}
		```
		"""
	}

	/// The import's last page at the app window's size, grown to show the whole list where the screen has room.
	private static func upgradePage(_ flow: OnboardingFlow) async throws -> TakeoverWindow {
		func stage(height: CGFloat) async -> TakeoverWindow {
			let window = Picture.stage(CGSize(width: ScreenPicture.size.width, height: height), identities: .empty) { OnboardingView(flow: flow, chooseZip: {}) }
			await window.settle(1)
			return window
		}
		let window = await stage(height: ScreenPicture.size.height)
		let list = try #require(
			TakeoverWindow.views(in: window.host, of: NSScrollView.self)
				.min { $0.convert($0.bounds, to: window.host).minX < $1.convert($1.bounds, to: window.host).minX },
			"the page scrolls"
		)
		let document = try #require(list.documentView)
		let hidden = document.frame.height + list.contentInsets.top + list.contentInsets.bottom - list.contentView.bounds.height
		guard hidden > 0 else { return window }
		window.close()
		let needed = ScreenPicture.size.height + hidden.rounded(.up)
		let room = NSScreen.main?.visibleFrame.height ?? ScreenPicture.size.height
		if needed > room { print("import-actual: the list needs \(needed) points and the screen has \(room), so its end is under the footer") }
		return await stage(height: max(ScreenPicture.size.height, min(needed, room)))
	}

	/// Setup for a new budget, answered the way the guide describes it, shown at `step` in the app window's size.
	private static func newBudget(at step: OnboardingFlow.Step, named name: String, _ answer: (OnboardingFlow) async throws -> Void) async throws {
		let scratch = URL.temporaryDirectory.appending(path: "veritas-pictures-setup-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: scratch) }
		let (library, panels) = RealBudgets.library(in: scratch)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
		workspace.startNewBudgetAtHello()
		let flow = try #require(workspace.onboarding)
		await flow.loadCurrencies()
		flow.choose(source: .fresh)
		var steps = 0
		while flow.step != step, steps < 20 {
			switch flow.step {
			case .basics: flow.setup.name = "Our Budget"
			case .income:
				flow.paycheckText = "2,400.50"
				flow.cadence = .twiceMonthly
			case .accounts:
				flow.setup.accounts = NewBudgetSetup.AccountDraft.suggestions.filter(\.isOn)
				flow.setup.accounts[0].balance = "3,200.00"
				flow.setup.accounts[1].balance = "1,500.00"
			default: break
			}
			await flow.advance()
			steps += 1
		}
		try #require(flow.step == step, "setup reaches \(step): \(flow.problem ?? "stopped at \(flow.step)")")
		try await answer(flow)
		let window = Picture.stage(ScreenPicture.size, identities: workspace.identities) { OnboardingView(flow: flow, chooseZip: {}) }
		defer { window.close() }
		try await Picture.take(name, [.light], in: window)
		await workspace.closeBudget()
	}

	private static func wrapped(_ body: (WorkspaceModel, WrappedModel) async throws -> Void) async throws {
		try await PictureHousehold.open { workspace in
			let model = WrappedModel(workspace: workspace, year: 2026, today: PictureHousehold.today)
			await model.load()
			try #require(!model.moments.isEmpty, "the household has a 2026 to wrap")
			try await body(workspace, model)
		}
	}
}
