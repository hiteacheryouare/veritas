import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// A percent, a count or a word saved with the cursor still in its field is saved as it's on screen. One nobody can read
/// keeps the dialog open and says why.
@MainActor
@Suite(.serialized, .processGlobals)
struct TypedNumberTests {
	private typealias Press = ConfirmButtonPressTests
	private typealias J = TakeoverJourneyTests

	private enum Way: String, CaseIterable { case returnKey = "Return", click = "a click on Save" }

	/// One field in a dialog that has just opened.
	private struct Form {
		let field: String
		var refused: (typed: String, says: String)?
		let typed: String
		let save: String
		var problem = ""
		var size = TakeoverSize.medium
		var before: (TakeoverWindow) async throws -> Void = { _ in }
		var isDone: (() -> Bool)?
		var ways = Way.allCases
		let view: AnyView
	}

	private func press(_ way: Way, _ form: Form, in window: TakeoverWindow, _ clock: PinnedClock) async throws {
		clock.moveOn()
		switch way {
		case .returnKey: await window.pressInField(.return, at: clock.now)
		case .click:
			window.click(try await window.middle(of: form.save))
			await window.settle()
		}
	}

	private func saves(_ open: () async throws -> Form, _ check: (Way) async throws -> Void) async throws {
		for way in Way.allCases {
			try await PinnedClock.hold { clock in
				let form = try await open()
				guard form.ways.contains(way) else { return }
				let window = TakeoverWindow(size: CGSize(width: 1100, height: 900)) { PresentedOnce(size: form.size) { form.view } }
				defer { window.close() }
				await window.settle(0.6)
				try await form.before(window)
				try await window.focusField(form.field)
				if let refused = form.refused {
					try await window.selectAllAndType(refused.typed)
					try await press(way, form, in: window, clock)
					let problem = try await Press.find(form.problem, in: window)
					#expect(Press.spoken(in: problem).joined().contains(refused.says), "\(refused.typed), \(way.rawValue)")
					#expect(!window.center.entries.isEmpty)
				}
				try await window.focusField(form.refused?.typed ?? form.field)
				try #require(window.window.firstResponder as? NSTextView).selectAll(nil)
				try #require(window.window.firstResponder as? NSTextView).insertText(form.typed, replacementRange: NSRange(location: NSNotFound, length: 0))
				try await press(way, form, in: window, clock)
				let isDone = form.isDone ?? { window.center.entries.isEmpty }
				#expect(await window.until(20, isDone), "\(form.typed), \(way.rawValue): \(Press.element(form.problem, in: window.host).map(Press.spoken(in:)) ?? [])")
				try await check(way)
			}
		}
	}

	// MARK: Bills

	private func bill(in model: BillsModel, _ change: (inout BillEditing) -> Void) async throws -> BillEditing {
		await model.startNew(.bill)
		model.editing?.draft.name = "Amber lamp \(model.bills.count)"
		model.editing?.own = .account(accountId: J.checking)
		model.editing?.draft.amount = .exact(amount: 1_100)
		model.editing?.repeats = true
		var editing = try #require(model.editing)
		change(&editing)
		model.editing = editing
		return editing
	}

	private func savedRule(in model: BillsModel, since before: Set<String>) throws -> BillRepeat {
		let bill = try #require(model.bills.first { !before.contains($0.id) })
		guard case .repeat(let rule)? = bill.draft?.date else { throw FfiError.Invalid(message: "a repeating bill") }
		return rule
	}

	@Test func howOftenABillRepeats() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			var before: Set<String> = []
			try await saves {
				before = Set(model.bills.map(\.id))
				let editing = try await bill(in: model) {
					$0.rule?.frequency = .weekly
					$0.rule?.interval = 2
				}
				return Form(
					field: "2", refused: ("1.5", "Enter a whole number of weeks, such as 1 or 3."), typed: "13", save: "billEditor.save", problem: "billEditor.problem",
					isDone: { model.bills.contains { !before.contains($0.id) } }, view: AnyView(BillEditor(model: model, editing: editing))
				)
			} _: { way in
				let saved = try savedRule(in: model, since: before)
				#expect(saved.interval == 13, "\(way.rawValue)")
			}
		}
	}

	@Test func howManyTimesABillRepeats() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			var before: Set<String> = []
			try await saves {
				before = Set(model.bills.map(\.id))
				let editing = try await bill(in: model) { $0.rule?.end = .afterOccurrences(count: 12) }
				return Form(
					field: "12", refused: ("12abc", "Enter a whole number of times, such as 12."), typed: "30", save: "billEditor.save", problem: "billEditor.problem",
					isDone: { model.bills.contains { !before.contains($0.id) } }, view: AnyView(BillEditor(model: model, editing: editing))
				)
			} _: { way in
				let saved = try savedRule(in: model, since: before)
				#expect(saved.end == .afterOccurrences(count: 30), "\(way.rawValue)")
			}
		}
	}

	private func picker(in window: TakeoverWindow) throws -> NSDatePicker {
		try #require(TakeoverWindow.views(in: window.host, of: NSDatePicker.self).first, "a date field")
	}

	/// Presses while the field still waits for a second digit. It hands its date over by itself after about a second, and a
	/// press later than that would pass whatever Save does.
	private func quickly(_ typed: [String], in window: TakeoverWindow, _ press: () async throws -> Void) async rethrows {
		let clock = ContinuousClock(), start = clock.now
		for key in typed { window.typeKey(key, code: key == "\t" ? 48 : 0) }
		try await press()
		#expect(clock.now - start < .milliseconds(800), "too late to show anything")
	}

	private enum DatePress: String, CaseIterable { case returnKey = "Return", click = "a click on Save", voiceOver = "a VoiceOver press on Save" }

	/// The first digit of a month is January until a second one makes it October, and a year of two digits is one of this
	/// century. The field already shows it.
	@Test(arguments: [(["1"], "2027-01-15"), (["\t", "\t", "2", "6"], "2026-11-15"), (["\t", "\t", "2", "8"], "2028-11-15")]) func aDateTypedJustBeforeSave(_ typed: [String], _ saves: String) async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			for way in DatePress.allCases {
				try await PinnedClock.hold { clock in
					let before = Set(model.bills.map(\.id))
					let editing = try await bill(in: model) { ($0.repeats, $0.firstDate) = (false, "2027-11-15") }
					let window = TakeoverWindow(size: CGSize(width: 1100, height: 900)) { PresentedOnce(size: .medium) { BillEditor(model: model, editing: editing).environment(\.locale, Locale(identifier: "en_US")) } }
					defer { window.close() }
					let save = try await Press.enabled("billEditor.save", in: window)
					await window.settle(0.6)
					let middle = try await window.middle(of: "billEditor.save")
					try #require(window.window.makeFirstResponder(try picker(in: window)))
					clock.moveOn()
					await quickly(typed, in: window) {
						switch way {
						case .returnKey: await window.pressInField(.return, at: clock.now)
						case .click: window.click(middle)
						case .voiceOver: _ = save.perform(NSSelectorFromString("accessibilityPerformPress"))
						}
					}
					// Return finishes the date, and the next one saves.
					if way == .returnKey {
						clock.moveOn()
						await clock.press(.return, in: window)
					}
					#expect(await window.until(20) { model.editing == nil && model.bills.contains { !before.contains($0.id) } }, "\(way.rawValue)")
					let saved = try #require(model.bills.first { !before.contains($0.id) })
					#expect(saved.draft?.date == .once(date: saves), "\(way.rawValue): \(String(describing: saved.draft?.date))")
				}
			}
		}
	}

	/// The field hands a date over by itself after a pause, in the middle of a year too.
	@Test func aYearTypedWithPauses() async throws {
		let year = ["\t", "\t"], day = { (text: String) in try #require(CivilDate.date(text)) }
		let limits = try day("2026-11-20")...day("2029-06-30"), past = try day("1950-01-01")...day("2027-12-30")
		for (typed, range, says) in [
			([year + ["2", "6"]], nil, "2026-11-15"), ([year + ["2", "0"], ["2", "6"]], nil, "2026-11-15"), ([year + ["2", "0"], ["2", "0", "2", "6"]], nil, "2026-11-15"),
			([year + ["1", "2", "6"]], nil, "0126-11-15"),
			([year + ["2", "8"]], limits, "2028-11-15"), ([year + ["2", "6"]], limits, "2026-11-20"), ([year + ["3", "0"]], limits, "2029-06-30"),
			([year + ["2", "0", "2", "8"]], limits, "2028-11-15"), ([year + ["9", "8"]], past, "1998-11-15"), ([year + ["9", "8"]], limits, "2029-06-30")
		] as [([[String]], ClosedRange<Date>?, String)] {
			let dates = Dates()
			dates.range = range
			let window = TakeoverWindow { DatesForm(dates: dates) }
			defer { window.close() }
			await window.settle(0.6)
			let first = try firstPicker(in: window)
			try #require(window.window.makeFirstResponder(first))
			for keys in typed {
				for key in keys { window.typeKey(key, code: key == "\t" ? 48 : 0) }
				await window.settle(1.5)
			}
			#expect(dates.shown[0] == says && CivilDate.text(first.dateValue) == says, "\(typed) \(dates.shown[0])")
		}
	}

	/// The calendar goes by the field's earliest day, so that is only off between a digit and what comes next.
	@Test(.timeLimit(.minutes(1))) func theEarliestDayIsOffOnlyWhileADigitWaits() async throws {
		let dates = Dates(), first = try #require(CivilDate.date("2026-11-20"))
		dates.range = first...(.distantFuture)
		let window = TakeoverWindow { DatesForm(dates: dates) }
		defer { window.close() }
		await window.settle(0.6)
		let picker = try firstPicker(in: window), text = CGPoint(x: 10, y: picker.bounds.midY)
		try #require(window.window.makeFirstResponder(picker))
		await quickly(["1"], in: window) {
			#expect(picker.minDate == nil)
			let point = picker.convert(text, to: nil)
			window.showClick(CGPoint(x: point.x, y: window.host.bounds.height - point.y))
			#expect(picker.minDate == first && dates.shown[0] == "2027-01-15", "before a calendar can open: \(dates.shown[0])")
		}
		for (key, code) in [("\u{F703}", 124), ("\t", 48), ("", 63)] as [(String, UInt16)] {
			window.typeKey(key, code: code)
			#expect(picker.minDate == first, "\(code)")
		}
	}

	@Test func aGoalsYearOfTwoDigits() async throws {
		try await withAllFeaturesBudget { workspace in
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			for year in ["26", "28"] {
				let window = TakeoverWindow(size: CGSize(width: 1100, height: 900)) { PresentedOnce(size: .medium) { NewGoalSheet(goals: goals).environment(\.locale, Locale(identifier: "en_US")) } }
				defer { window.close() }
				try await window.waitForTextFocus()
				try await window.type("Canoe \(year)")
				let target = try #require(TakeoverWindow.textField(in: window.host) { $0 is FocusingTextField })
				try #require(window.window.makeFirstResponder(target))
				try #require(window.window.firstResponder as? NSTextView).insertText("500", replacementRange: NSRange(location: NSNotFound, length: 0))
				_ = try await Press.enabled("newGoal.create", in: window)
				let create = try await window.middle(of: "newGoal.create"), picker = try picker(in: window)
				let first = CivilDate.text(try #require(picker.minDate)), typed = "20\(year)" + CivilDate.text(picker.dateValue).dropFirst(4)
				try #require(window.window.makeFirstResponder(picker))
				try await quickly(["\t", "\t"] + year.map(String.init), in: window) { try click(create, in: window) }
				#expect(await window.until(20) { window.center.entries.isEmpty })
				#expect(goals.goals.first { $0.name == "Canoe \(year)" }?.targetDate == max(first, typed))
			}
		}
	}

	private func firstPicker(in window: TakeoverWindow) throws -> NSDatePicker {
		try #require(TakeoverWindow.views(in: window.host, of: NSDatePicker.self).max { $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY })
	}

	// MARK: Rules

	private func savedDraft(in model: RulesModel, since before: Set<String>) throws -> RuleDraft {
		model.edit(try #require(model.rules.first { !before.contains($0.id) }))
		defer { model.cancelEditing() }
		return try #require(model.editing).draft
	}

	@Test func aSplitsPercent() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = RulesModel(workspace: workspace)
			await model.load()
			var before: Set<String> = []
			try await saves {
				before = Set(model.rules.map(\.id))
				model.startNew()
				var editing = try #require(model.editing)
				editing.draft.conditions = [RuleCondition(field: .notes, op: .contains, value: .text(text: "Trattoria"))]
				editing.draft.actions = []
				editing.addSplitLine()
				editing.setAllocation(.percent, line: 1)
				editing.draft.actions[0].value = .percent(percent: 40)
				editing.addSplitLine()
				model.editing = editing
				return Form(
					field: "40", refused: ("12abc", "Enter a percent, such as 10 or 2.5."), typed: "33.333", save: "ruleEditor.save", problem: "ruleEditor.problem", size: .large,
					isDone: { model.rules.contains { !before.contains($0.id) } }, view: AnyView(RuleEditorSheet(model: model))
				)
			} _: { way in
				let saved = try savedDraft(in: model, since: before)
				#expect(saved.actions.first?.value == .percent(percent: 33.333), "\(way.rawValue)")
			}
		}
	}

	/// Return in the field adds the word, so only a click leaves it there.
	@Test func aWordStillInItsAddField() async throws {
		try await withAllFeaturesBudget { workspace in
			let model = RulesModel(workspace: workspace)
			await model.load()
			for (typed, says) in [("Osteria", ["Trattoria", "Osteria"]), (" Trattoria ", ["Trattoria"])] {
				var before: Set<String> = []
				try await saves {
					before = Set(model.rules.map(\.id))
					model.startNew()
					model.editing?.draft.conditions = [RuleCondition(field: .importedPayee, op: .oneOf, value: .texts(texts: ["Trattoria"]))]
					model.editing?.draft.actions = [RuleAction(op: .set, field: .category, value: .id(id: J.groceries), splitIndex: 0)]
					return Form(field: "Add", typed: typed, save: "ruleEditor.save", size: .large, isDone: { model.rules.contains { !before.contains($0.id) } }, ways: [.click], view: AnyView(RuleEditorSheet(model: model)))
				} _: { way in
					let saved = try savedDraft(in: model, since: before)
					#expect(saved.conditions.first?.value == .texts(texts: says), "\(way.rawValue)")
				}
			}
		}
	}

	// MARK: Reports

	private func stub() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	@Test func howOftenAWhatIfRepeats() async throws {
		let model = WhatIfsModel(workspace: await stub(), today: { "2026-11-26" })
		await model.load()
		let idea = NewWhatIf(model: model)
		idea.name = "Lessons"
		let id = try #require(await idea.save(.recurring(start: "2027-01-10", endMonth: nil, cadence: .everyWeeks(count: 2), accountId: "checking", categoryId: nil, amount: -4_000)))
		try await saves {
			let old = try #require(model.scenarios.first { $0.id == id }?.events.first)
			_ = await model.edit(old.id, in: id, to: .recurring(start: "2027-01-10", endMonth: nil, cadence: .everyWeeks(count: 2), accountId: "checking", categoryId: nil, amount: -4_000)) { _ in }
			let scenario = try #require(model.scenarios.first { $0.id == id }), event = try #require(scenario.events.first)
			let editing = EventEditing(scenario: scenario, event: event)
			return Form(
				field: "2", refused: ("1.5", "Enter a whole number of weeks, such as 1 or 3."), typed: "6", save: "whatIf.save", problem: "whatIf.problem",
				view: AnyView(EventSheet(model: model, editing: editing))
			)
		} _: { way in
			guard case .recurring(_, _, let cadence, _, _, _)? = model.scenarios.first(where: { $0.id == id })?.events.first?.change else {
				Issue.record("a repeating event")
				return
			}
			#expect(cadence == .everyWeeks(count: 6), "\(way.rawValue)")
		}
	}

	@Test func aOneOffWithdrawalsTax() async throws {
		let workspace = await stub(), dashboard = DashboardModel(workspace: workspace)
		await dashboard.load()
		let card = try #require(dashboard.sheets.flatMap(\.cards).first { $0.kind == .monteCarlo })
		var added: WidgetConfig?
		try await saves {
			added = nil
			let editor = CardEditorModel(workspace: workspace, card: card, kind: .monteCarlo, target: .new)
			await editor.load()
			var plan = try #require(editor.config.monteCarlo)
			plan.lumpSums = [plan.newLumpSum]
			(plan.lumpSums[0].amount, plan.lumpSums[0].taxRate) = (5_000, 0.11)
			editor.config.monteCarlo = plan
			return Form(
				field: "11%", refused: ("12abc", "Enter a percent, such as 10 or 2.5."), typed: "17.5", save: "editor.save", problem: "editor.amountProblem", size: .large,
				before: { try await Press.press("widgetConfig.lumpSum.more.0", in: $0) },
				view: AnyView(CardEditor(model: editor, reports: []) { added = $0; return true })
			)
		} _: { way in
			#expect(added?.monteCarlo?.lumpSums.first?.taxRate == 0.175, "\(way.rawValue)")
		}
	}

	/// The highest amount is asked about only while the bill is between two.
	@Test func aHighestAmountThatWentWithItsRow() async throws {
		try await withAllFeaturesBudget { workspace in
			let bills = BillsModel(workspace: workspace)
			await bills.load()
			await bills.startNew(.bill)
			bills.editing?.draft.name = "Water"
			bills.editing?.draft.amount = .between(low: -4_000, high: -6_000)
			let editing = try #require(bills.editing)
			let window = TakeoverWindow(size: CGSize(width: 1100, height: 1000)) { PresentedOnce(size: .medium) { BillEditor(model: bills, editing: editing) } }
			defer { window.close() }
			await window.settle(0.6)
			try await window.focusField("60.00")
			try await window.selectAllAndType("4+")
			window.click(try await window.middle(of: "billEditor.save"))
			_ = try await Press.find("billEditor.problem", in: window)
			let middle = try await window.middle(of: "billEditor.amountKind")
			#expect(await ShownMenu.choose("Exactly", in: window) { window.click(middle) })
			#expect(await window.until(10) { Press.element("billEditor.amountHigh", in: window.host) == nil && Press.element("billEditor.problem", in: window.host) == nil })
		}
	}

	/// A click as the app gets it, so what watches for clicks sees it.
	private func click(_ point: CGPoint, in window: TakeoverWindow) throws {
		let finishes = window.finishesTracking(at: point)
		defer { finishes() }
		for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
			NSApp.sendEvent(try #require(NSEvent.mouseEvent(
				with: type, location: CGPoint(x: point.x, y: window.host.bounds.height - point.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
			)))
		}
	}

	@MainActor
	@Observable
	fileprivate final class Dates {
		var first = CivilDate.date("2027-11-15") ?? .distantPast
		var range: ClosedRange<Date>?
		var second = CivilDate.date("2027-11-15") ?? .distantPast
		var name = ""
		let amount = AmountFieldModel(amount: 1_100, style: .commaDot, reader: CoreAmountReader())
		var pressed: [String] = []
		var shown: [String] { [first, second].map { CivilDate.text($0) } }
	}

	private struct DatesForm: View {
		@Bindable var dates: Dates

		var body: some View {
			VStack {
				DatePicker("First", selection: $dates.first, in: dates.range ?? Date.distantPast...Date.distantFuture, displayedComponents: .date)
					.veritasDatePicker()
					.accessibilityIdentifier("dates.first")
				DatePicker("Second", selection: $dates.second, displayedComponents: .date)
					.veritasDatePicker()
					.accessibilityIdentifier("dates.second")
				TextField("Name", text: $dates.name)
					.accessibilityIdentifier("dates.name")
				AmountTextField(field: dates.amount, takesFocus: false)
					.accessibilityIdentifier("dates.amount")
				Picker("Kind", selection: .constant(1)) { Text("One").tag(1) }
					.accessibilityIdentifier("dates.menu")
				Button("Add") { dates.pressed = dates.shown }
					.accessibilityIdentifier("dates.add")
			}
			.environment(\.locale, Locale(identifier: "en_US"))
			.frame(width: 300)
		}
	}

	/// Whatever is clicked, the field hands over what it shows at once. A test can't let a click reach a text or date field, so it
	/// gives those the keys itself and only shows that they stay there.
	@Test(.timeLimit(.minutes(2))) func aClickAnywhereElseFinishesATypedDate() async throws {
		for place in ["add", "name", "amount", "second", "menu"] {
			let dates = Dates()
			let window = TakeoverWindow { DatesForm(dates: dates) }
			defer { window.close() }
			await window.settle(0.6)
			let pickers = TakeoverWindow.views(in: window.host, of: NSDatePicker.self)
			let first = try firstPicker(in: window)
			let second = try #require(pickers.first { $0 !== first })
			let middle = try await window.middle(of: "dates.\(place)")
			try #require(window.window.makeFirstResponder(first))
			let clock = ContinuousClock(), start = clock.now
			window.typeKey("1")
			#expect(dates.shown == ["2027-11-15", "2027-11-15"], "the field still waits for a second digit")
			if place == "menu" {
				let down = NSEvent.mouseEvent(
					with: .leftMouseDown, location: CGPoint(x: middle.x, y: window.host.bounds.height - middle.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
					windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
				)
				var isAtOnce = false
				let opens = await ShownMenu.choose("One", in: window) {
					down.map(NSApp.sendEvent)
					isAtOnce = dates.shown[0] == "2027-01-15" && clock.now - start < .milliseconds(800)
				}
				#expect(opens && isAtOnce, "the menu opens, and the date is there before it")
			} else {
				let field: NSView? = switch place {
				case "name": TakeoverWindow.textField(in: window.host) { !($0 is FocusingTextField) }
				case "amount": TakeoverWindow.textField(in: window.host) { $0 is FocusingTextField }
				case "second": second
				default: nil
				}
				if let field {
					window.showClick(middle)
					#expect(dates.shown[0] == "2027-01-15", "\(place), before it has the keys")
					#expect(window.window.makeFirstResponder(field))
				} else {
					try click(middle, in: window)
				}
				#expect(dates.shown[0] == "2027-01-15" && clock.now - start < .milliseconds(800), "\(place), at once")
			}
			await window.settle()
			#expect(dates.shown == ["2027-01-15", "2027-11-15"], "\(place)")
			let keys = window.window.firstResponder
			switch place {
			case "add": #expect(dates.pressed == dates.shown && keys === first)
			case "name": #expect((keys as? NSTextView)?.delegate is NSTextField, "\(String(describing: keys))")
			case "amount": #expect((keys as? NSTextView)?.delegate is FocusingTextField, "\(String(describing: keys))")
			case "second": #expect(keys === second, "\(String(describing: keys))")
			default: #expect(!(keys === second))
			}
		}
		#expect(await window(closes: { DateTyping.isWatchingClicks == false }))
	}

	private func window(closes check: @escaping () -> Bool) async -> Bool {
		for _ in 0..<100 where !check() { try? await Task.sleep(for: .milliseconds(50)) }
		return check()
	}

	/// Leaving with half a date typed saves nothing and asks nothing.
	@Test(arguments: [true, false]) func leavingWithHalfADateTyped(_ byClick: Bool) async throws {
		try await withAllFeaturesBudget { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let editing = try await bill(in: model) { ($0.repeats, $0.firstDate) = (false, "2027-11-15") }
			let window = TakeoverWindow(size: CGSize(width: 1100, height: 900)) { PresentedOnce(size: .medium) { BillEditor(model: model, editing: editing).environment(\.locale, Locale(identifier: "en_US")) } }
			defer { window.close() }
			_ = try await Press.enabled("billEditor.cancel", in: window)
			await window.settle(0.6)
			let cancel = try await window.middle(of: "billEditor.cancel"), steps = workspace.stepCount
			try #require(window.window.makeFirstResponder(try picker(in: window)))
			try await quickly(["1"], in: window) {
				if byClick { try click(cancel, in: window) } else { await window.press(.escape) }
			}
			#expect(await window.until(10) { window.center.entries.isEmpty })
			#expect(workspace.stepCount == steps && workspace.alert == nil)
		}
	}
}
