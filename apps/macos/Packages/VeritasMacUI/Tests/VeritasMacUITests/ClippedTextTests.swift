import AppKit
import SwiftUI
import Synchronization
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Every string SwiftUI shortened to fit, read off the text it draws, so buttons, menus and pickers count too.
final class ShortenedText: Sendable {
	struct Drawn: Hashable, Sendable {
		let text: String
		let width: CGFloat
	}

	private let drawn = Mutex<Set<Drawn>>([])

	func forget() { drawn.withLock { $0 = [] } }

	var all: [Drawn] { drawn.withLock { $0.sorted { $0.text < $1.text } } }

	fileprivate func note(_ layout: Text.Layout) {
		let width = layout.reduce(0) { max($0, $1.typographicBounds.width) }
		drawn.withLock { _ = $0.insert(Drawn(text: Self.words(of: layout), width: width)) }
	}

	/// The layout keeps its words in the fragment it draws; there is no public way to them.
	private static func words(of layout: Text.Layout) -> String {
		var text = ""
		dump(layout, to: &text, maxDepth: 6)
		return text.matches(of: /NSTextLineFragment: 0x[0-9a-f]+ "(.*)">/.dotMatchesNewlines(false)).map { String($0.output.1) }.joined(separator: " ")
	}
}

struct ShortenedTextRenderer: TextRenderer {
	let found: ShortenedText
	let pass: Int

	func draw(layout: Text.Layout, in context: inout GraphicsContext) {
		for line in layout { context.draw(line) }
		if layout.isTruncated { found.note(layout) }
	}
}

/// Text is drawn at widths it only has while a page is still laying out, so a page is
/// judged on one more drawing after it settles. Raising `count` draws every string again.
@MainActor @Observable
private final class Pass {
	var count = 0
}

private struct Redrawn<Content: View>: View {
	let content: Content
	let found: ShortenedText
	let pass: Pass

	var body: some View {
		content.textRenderer(ShortenedTextRenderer(found: found, pass: pass.count))
	}
}

/// Pages and dialogs at the smallest window, on a budget whose accounts, envelopes, payees and
/// bills all have long names and six- and seven-figure amounts. A label, a button or an amount
/// that is shortened fails, and so does anything that runs past the page's or the card's edge.
/// A name someone typed may shorten at the end, but it keeps enough to tell which one it is,
/// and a file path shortens in the middle.
@MainActor
@Suite(.serialized)
struct ClippedTextTests {
	static let typed = "for the whole family up north"
	static let pageWidth = WorkspaceWindow.minimumSize.width - Size.sidebar - 1

	static let longNames = """
		UPDATE accounts SET name = name || ' \(typed)';
		UPDATE categories SET name = name || ' \(typed)';
		UPDATE category_groups SET name = name || ' \(typed)';
		UPDATE payees SET name = name || ' \(typed)' WHERE transfer_acct IS NULL AND name <> '';
		UPDATE schedules SET name = COALESCE(name, 'Bill') || ' \(typed)';
		UPDATE transactions SET amount = amount * 100;
		UPDATE zero_budgets SET amount = amount * 100;
		"""

	static func withLongNames(_ body: (WorkspaceModel) async throws -> Void) async throws {
		let folder = URL.temporaryDirectory.appending(path: "veritas-clipped-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: folder) }
		let (library, panels) = RealBudgets.library(in: folder)
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
		await workspace.importActualZip(try RealBudgets.actualZip(RealBudgets.fixture("all-features"), editedWith: longNames, in: folder))
		try #require(workspace.phase == .open, "\(String(describing: workspace.alert))")
		do {
			try await body(workspace)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}

	/// What's wrong with `view` drawn `width` wide, once it has loaded and settled.
	static func problems(_ name: String, _ view: some View, width: CGFloat, height: CGFloat = 2_400, leastName: CGFloat = 72) async throws -> [String] {
		_ = NSApplication.shared
		let found = ShortenedText()
		let pass = Pass()
		let hosting = NSHostingController(rootView: Redrawn(content: view.environment(\.rendersOffscreen, true), found: found, pass: pass)
			.background(.surfaceWindow))
		hosting.sizingOptions = [.minSize]
		let window = UnconstrainedWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		defer { window.close() }
		window.contentViewController = hosting
		window.setContentSize(NSSize(width: width, height: height))
		window.orderFront(nil)
		var last: (CGFloat, Int) = (-1, -1)
		var settled = 0
		for _ in 0..<150 where settled < 15 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			let now = (window.contentMinSize.width, found.all.count)
			settled = now == last ? settled + 1 : 0
			last = now
		}
		found.forget()
		pass.count += 1
		for _ in 0..<5 {
			try await Task.sleep(for: .milliseconds(20))
			window.displayIfNeeded()
		}
		if let folder = ProcessInfo.processInfo.environment["VERITAS_CLIPPED_SHOTS"], let host = window.contentView, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
			host.cacheDisplay(in: host.bounds, to: bitmap)
			try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name).png"))
		}
		var problems = found.all.compactMap { drawn -> String? in
			let isName = drawn.text.contains(typed) || typed.split(separator: " ").contains { drawn.text.hasSuffix($0) }
				|| ("for the ".count...typed.count).contains { drawn.text.hasSuffix(typed.prefix($0)) }
			let isPath = drawn.text.hasPrefix("/")
			guard !isPath, !isName || drawn.width < leastName else { return nil }
			return "\(name): \"\(drawn.text)\" is shortened to \(Int(drawn.width)) pt"
		}
		problems += cutPrompts(in: window.contentView).map { "\(name): the prompt \"\($0)\" is cut off" }
		if last.0 > width + 0.5 { problems.append("\(name): needs \(Int(last.0)) of \(Int(width)) pt") }
		return problems
	}

	/// A field's prompt is AppKit's to draw, so SwiftUI never says it was shortened.
	private static func cutPrompts(in view: NSView?) -> [String] {
		guard let view else { return [] }
		var cut = view.subviews.flatMap { cutPrompts(in: $0) }
		if let field = view as? NSTextField, field.isEditable, field.stringValue.isEmpty {
			let prompt = field.placeholderAttributedString ?? NSAttributedString(string: field.placeholderString ?? "", attributes: [.font: field.font ?? .systemFont(ofSize: NSFont.systemFontSize)])
			if prompt.size().width > field.bounds.width + 0.5 { cut.append(prompt.string) }
		}
		return cut
	}

	private final class UnconstrainedWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	/// Pages still being rebuilt, whose shortened labels are fixed there.
	static let beingRebuilt: Set<Screen> = []

	/// The rest of these tests expect nothing, so this one proves the detector sees something.
	@Test func whatIsCutOffIsFound() async throws {
		let long = "Cleared and uncleared transactions"
		let views: [(String, AnyView)] = [
			("text", AnyView(Text(long).lineLimit(1))),
			("button", AnyView(Button(long) {}.lineLimit(1).buttonStyle(.secondary))),
			("prompt", AnyView(TextField(long, text: .constant("")).textFieldStyle(.plain))),
			("figure", AnyView(Text("$1,234,567.89").font(.figures(.title)).lineLimit(1)))
		]
		for (name, view) in views {
			let problems = try await Self.problems(name, view.frame(width: 60), width: 200, height: 100)
			#expect(!problems.isEmpty, "a shortened \(name) went unseen")
		}
		#expect(try await Self.problems("whole", Text(long), width: 400, height: 100).isEmpty)
	}

	@Test func nothingIsCutOffOnAnyPage() async throws {
		try await Self.withLongNames { workspace in
			let accounts = workspace.overview?.accounts ?? []
			let pages = Screen.allCases.filter { ![.settings, .wrapped].contains($0) && !Self.beingRebuilt.contains($0) }.map { Destination.screen($0) }
				+ accounts.map { .account(id: $0.id) } + CombinedRegister.allCases.map { .combined($0) }
			let defaults = InMemoryDefaults()
			var problems: [String] = []
			for page in pages {
				workspace.go(to: page)
				problems += try await Self.problems("\(page)", WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults)).page, width: Self.pageWidth)
			}
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}

	@Test func aStatusAndALongTagShareTheFilterRow() async throws {
		try await Self.withLongNames { workspace in
			let register = RegisterModel(workspace: workspace, scope: .account(accountId: try #require(workspace.overview?.accounts.first?.id)))
			await register.load()
			await register.setFilter {
				$0.status = .reconciled
				$0.tag = "reimbursable \(Self.typed)"
			}
			let row = RegisterFilters(register: register, search: .constant(""), find: .constant(false)).padding(.horizontal, Spacing.s5)
			var problems: [String] = []
			for width in [Self.pageWidth, 1_000 - Size.sidebar - 1] {
				problems += try await Self.problems("filters-\(Int(width))", row, width: width, height: 100)
			}
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")

			await register.setFilter { $0.tag = nil }
			let host = NSHostingView(rootView: row.frame(width: Self.pageWidth))
			let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.pageWidth, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			window.contentView = host
			defer { window.close() }
			for (tag, lines) in [(String?.none, 1), ("reimbursable \(Self.typed)", 2), (nil, 1)] {
				await register.setFilter { $0.tag = tag }
				for _ in 0..<100 where (host.fittingSize.height > 48) != (lines == 2) { try await Task.sleep(for: .milliseconds(10)) }
				#expect((host.fittingSize.height > 48) == (lines == 2), "the chips take \(lines) line(s), \(host.fittingSize.height) pt")
			}
		}
	}

	@Test func nothingIsCutOffWithSeveralMonthsOrInDenseRows() async throws {
		try await Self.withLongNames { workspace in
			workspace.go(to: .screen(.budget))
			let page = WorkspaceView(model: workspace, tour: GuidedTour(defaults: InMemoryDefaults())).page
			var problems: [String] = []
			for months in [1, 2, 3] {
				workspace.chooseMonthCount(months)
				for dense in [false, true] {
					workspace.setDense(dense)
					for width in [Self.pageWidth, 1_440 - Size.sidebar - 1] {
						problems += try await Self.problems("\(months) months\(dense ? ", dense" : ""), \(Int(width)) pt", page, width: width)
					}
				}
			}
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}

	@Test func nothingIsCutOffInTheSidebarOrSettings() async throws {
		try await Self.withLongNames { workspace in
			var problems = try await Self.problems("sidebar", SidebarView(model: workspace), width: Size.sidebar, leastName: 48)
			for group in SettingsGroup.allCases {
				problems += try await Self.problems("Settings, \(group.rawValue)", SettingsPopup(model: workspace, group: group), width: TakeoverSize.large.width, height: 1_600)
			}
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}

	@Test func nothingIsCutOffInBudgetAndGoalDialogs() async throws {
		try await Self.withLongNames { workspace in
			let screen = BudgetScreenModel(workspace: workspace)
			await screen.load()
			let group = try #require(screen.groups.first { !$0.isIncome })
			let envelope = try #require(screen.spendingEnvelopes.first { $0.note != nil })
			let small = TakeoverSize.small.width
			let medium = TakeoverSize.medium.width
			var problems = try await Self.problems("Move budget", MoveBudgetSheet(screen: screen, from: envelope.id), width: small)
			problems += try await Self.problems("Cover", CoverPopover(screen: screen, envelope: envelope, split: { _ in }, close: {}), width: CoverPopover.width)
			problems += try await Self.problems("Envelope note", NotePopover(screen: screen, envelope: envelope, close: {}).fixedSize(), width: 400)
			problems += try await Self.problems("Rename", NamePrompt(title: "Rename envelope", action: "Rename", name: envelope.name, close: {}) { _ in true }.fixedSize(), width: 400)
			problems += try await Self.problems("New envelope", NamePrompt(title: "New envelope in \(group.name)", action: "Add Envelope", close: {}) { _ in true }.fixedSize(), width: 480)
			problems += try await Self.problems("Move history", DeleteMovingHistorySheet(model: DeleteMovingModel(screen: screen, envelope: envelope, taxBucket: nil), transactions: 1_400, budgetedMonths: 60), width: medium)
			problems += try await Self.problems("Turn into goal", TurnIntoGoalSheet(model: screen.turnIntoGoalEditor(for: envelope.id), name: envelope.name), width: medium)
			problems += try await Self.problems("Emoji", CategoryEmojiSheet(model: screen.emojiEditor(for: envelope.id), name: envelope.name), width: small)
			for kind in [NewFromMenuSheet.Kind.group, .envelope] {
				problems += try await Self.problems("New from menu, \(kind)", NewFromMenuSheet(kind: kind, screen: screen), width: small)
			}
			let goals = GoalsScreenModel(workspace: workspace)
			await goals.load()
			problems += try await Self.problems("New goal", NewGoalSheet(goals: goals), width: medium)
			if let goal = goals.open.first {
				problems += try await Self.problems("Close goal", BudgetSplit(goals.closer(for: goal)), width: medium)
				problems += try await Self.problems("Retarget goal", RetargetGoalSheet(goals: goals, goal: goal), width: small)
				problems += try await Self.problems("Turn into envelope", TurnIntoEnvelopeSheet(model: goals.turnIntoEnvelopeEditor(for: goal), name: goal.name), width: medium)
				problems += try await Self.problems("Goal icon", GoalIconSheet(goals: goals, goal: goal), width: small)
			}
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}

	@Test func nothingIsCutOffInAccountDialogs() async throws {
		try await Self.withLongNames { workspace in
			let model = AccountsModel(workspace: workspace)
			await model.load()
			let small = TakeoverSize.small.width
			let medium = TakeoverSize.medium.width
			let checking = try #require(model.onBudget.first)
			let asset = try #require(model.offBudget.first)
			var problems: [String] = []
			for account in [checking, asset] {
				problems += try await Self.problems("Close \(account.name)", CloseAccountSheet(model: model, account: account, workspace: workspace), width: small)
				problems += try await Self.problems("Account type \(account.name)", AccountTypeSheet(model: AccountTypeModel(workspace: workspace, accountID: account.id)), width: medium)
			}
			problems += try await Self.problems("Account picture", AccountIdentitySheet(model: AccountIdentityPickerModel(workspace: workspace, accountID: checking.id), name: checking.name), width: medium)
			problems += try await Self.problems("Payees", PayeesSheet(model: PayeesModel(workspace: workspace)), width: TakeoverSize.large.width, height: 700)
			let loan = try #require(workspace.overview?.accounts.first { workspace.overview?.isLoan($0.id) == true })
			for opening in [LoanDetailsModel.Opening.asIs, .notPaying] {
				problems += try await Self.problems("Loan details, \(opening)", LoanDetailsSheet(model: LoanDetailsModel(workspace: workspace, accountID: loan.id, accountName: loan.name, opening: opening)) {}, width: small)
			}
			problems += try await Self.problems("Find the rate", FindRateSheet(model: FindRateModel(workspace: workspace, accountID: loan.id, accountName: loan.name, isLoan: true, balance: -loan.balance, finding: nil), chooseEnvelope: { _ in }) {}, width: small)
			let values = AssetValuesModel(workspace: workspace, accountID: asset.id)
			await values.load()
			problems += try await Self.problems("Update value", UpdateValueSheet(model: AssetValueEditorModel(workspace: workspace, accountID: asset.id, accountName: asset.name, editing: nil, today: WorkspaceModel.today()), delete: nil), width: medium)
			problems += try await Self.problems("Value history", ValueHistorySheet(model: values, edit: { _ in }, delete: { _ in }), width: medium)
			problems += try await Self.problems("Update all values", UpdateAllValuesSheet(model: UpdateAllValuesModel(workspace: workspace)), width: medium)
			problems += try await Self.problems("New transaction", TransactionSheet(workspace: workspace, accountID: checking.id), width: medium)
			problems += try await Self.problems("Move money", MoveMoneySheet(workspace: workspace, fromID: checking.id), width: medium)
			problems += try await Self.problems("Tags", TagManagerSheet(workspace: workspace), width: medium)
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}

	@Test func nothingIsCutOffInTheBillEditorOrIconPicker() async throws {
		try await Self.withLongNames { workspace in
			let model = BillsModel(workspace: workspace)
			await model.load()
			let medium = TakeoverSize.medium.width
			var problems: [String] = []
			for bill in model.bills where bill.draft != nil {
				await model.edit(bill)
				let editing = try #require(model.editing)
				problems += try await Self.problems("Bill \(bill.id)", BillEditor(model: model, editing: editing), width: medium, height: 1_100)
			}
			let names = model.names
			for filing in [BillFiling.bill, .paycheck, .scheduled] {
				await model.startNew(filing)
				var editing = try #require(model.editing)
				editing.draft.name = "Quarterly water, sewer and trash \(Self.typed)"
				editing.other = names.party(names.payees.first { $0.name.contains(Self.typed) }?.id)
				editing.own = workspace.overview?.accounts.first { $0.name.contains(Self.typed) }.map { .account(accountId: $0.id) }
				editing.draft.categoryId = names.categoryGroups.flatMap(\.envelopes).first { $0.name.contains(Self.typed) }?.id
				try #require(editing.other != nil && editing.own != nil && editing.draft.categoryId != nil)
				problems += try await Self.problems("New \(filing)", BillEditor(model: model, editing: editing), width: medium, height: 1_100)
				problems += try await Self.problems("Icon, \(filing)", IconPicker(name: editing.draft.name ?? "", icon: .letter) { _ in nil }, width: medium)
			}
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}

	@Test func nothingIsCutOffInTheBillCalendar() async throws {
		try await Self.withLongNames { workspace in
			workspace.go(to: .screen(.bills))
			let model = BillsModel(workspace: workspace)
			await model.load()
			var problems: [String] = []
			for width in [Self.pageWidth, 1_440 - Size.sidebar - 1] {
				problems += try await Self.problems("Calendar, \(Int(width)) pt", BillsScreen(workspace: workspace, model: model, showsCalendar: true), width: width)
			}
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}

	@Test func nothingIsCutOffInTheRuleEditor() async throws {
		try await Self.withLongNames { workspace in
			let rules = RulesModel(workspace: workspace)
			await rules.load()
			var problems: [String] = []
			for rule in rules.rules {
				rules.edit(rule)
				guard rules.editing != nil else { continue }
				problems += try await Self.problems("Rule \(rule.id)", RuleEditorSheet(model: rules), width: TakeoverSize.large.width, height: 900)
			}
			#expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
		}
	}
}
