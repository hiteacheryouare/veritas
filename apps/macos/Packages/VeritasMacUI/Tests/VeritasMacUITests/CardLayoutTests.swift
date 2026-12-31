import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// Cards measured on their own, without a window.
@MainActor
struct CardLayoutTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	private func size(of view: some View, in width: CGFloat) -> CGSize {
		NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 4_000))
	}

	private func change(_ id: String, _ op: String, _ name: String, figures: Int = 2, reason: String) -> SuggestionChange {
		let card = ProposalCard(
			changeId: id, op: op, summary: "Change \(name).", reason: reason, month: Month(year: 2026, month: 11), state: .pending, status: .ready,
			figures: ["Budgeted", "Available"].prefix(figures).map { ProposalFigure(subject: name, label: $0, before: .amount(amount: 12_000), after: .amount(amount: 13_500), afterTone: nil) },
			toBudget: [], notes: [], warnings: [], stale: [], large: [], approvable: true, rule: nil, ruleMatches: nil, transaction: nil, countedBefore: nil, fingerprint: id
		)
		return SuggestionChange(Suggestion(proposalId: "p", card: card), format: MoneyFormat())
	}

	@Test(arguments: [CGFloat(560), 640, 720, 900], [false, true])
	func aSuggestionTableIsAsWideAsItsCard(width: CGFloat, hasChecks: Bool) {
		let long = "Groceries, household supplies and everything from the corner shop"
		let month = ProposalToBudget(month: Month(year: 2026, month: 11), before: 5_000, after: 3_500, afterTone: .income)
		let tables: [(String, [SuggestionChange])] = [
			("two figures", [change("a", "budget.set", "Groceries", reason: "You went over in October.")]),
			("one figure", [change("a", "budget.set", "Salary", figures: 1, reason: "You went over in October.")]),
			("no reason", [change("a", "budget.set", "Groceries", reason: "")]),
			("long names", [change("a", "budget.set", long, reason: "You went over in October."), change("b", "budget.set", "Gifts", figures: 1, reason: "")]),
			("a goal", [change("a", "goal.update", "New bike", reason: "It costs more this year.")])
		]
		let checks = SuggestionChecks(isChecked: { _ in true }, isEnabled: true, current: nil) { _, _ in }
		for (name, changes) in tables {
			for toBudget in [[], [month]] {
				let table = SuggestionTable(changes: changes, toBudget: toBudget, format: MoneyFormat(), checks: hasChecks ? checks : nil)
				let drawn = size(of: table, in: width).width
				#expect(abs(drawn - width) < 0.5, "\(name) with \(toBudget.count) months is \(drawn) wide in \(width)")
			}
		}
	}

	@Test func theTypeKeepsItsLabelAndItsCardsWidthWithThreeChoices() async throws {
		let width = TakeoverSize.medium.width - 2 * Spacing.s5
		let frames = Frames()
		let row = BillTypeRow(filings: [.bill, .paycheck, .scheduled], selection: .constant(.bill))
		#expect(size(of: row, in: width).width <= width + 0.5)
		let host = NSHostingView(rootView: row.environment(\.frameReported) { id, frame in frames.byID[id] = frame })
		host.frame = CGRect(x: 0, y: 0, width: width, height: 120)
		for _ in 0..<100 where frames.byID["billEditor.filing.label"] == nil {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		let label = try #require(frames.byID["billEditor.filing.label"], "the label is laid out")
		let whole = size(of: Text("Type").font(.text(.body)), in: width)
		#expect(label.width >= whole.width - 0.5 && label.height >= whole.height - 0.5, "\(label) for \(whole)")
	}

	@Test func voiceOverReadsWhatALoansPaymentIncludes() async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		let window = UnshownWindow(size: CGSize(width: TakeoverSize.small.width, height: 240)) { LoanTermsRows(terms: LoanTermsModel(workspace: workspace)) }
		defer { window.close() }
		let payment = try await window.element("loan.payment")
		#expect(payment.value(forKey: "accessibilityHelp") as? String == InterestWords.paymentCaption)
	}

	/// Filing money in as a paycheck takes the choices from three to two. The window is never shown.
	@Test func theTypeKeepsTheKeyboardFocusWhenItsChoicesChange() async throws {
		let host = NSHostingView(rootView: BillTypeRow(filings: [.bill, .paycheck, .scheduled], selection: .constant(.bill)))
		let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 512, height: 120), styleMask: [.borderless], backing: .buffered, defer: true)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		func control(with segments: Int) async throws -> NSSegmentedControl {
			for _ in 0..<250 {
				host.layoutSubtreeIfNeeded()
				if let control = Self.segments(in: host), control.segmentCount == segments { return control }
				try await Task.sleep(for: .milliseconds(20))
			}
			return try #require(nil, "no control with \(segments) segments")
		}
		let three = try await control(with: 3)
		try #require(window.makeFirstResponder(three))
		host.rootView = BillTypeRow(filings: [.paycheck, .scheduled], selection: .constant(.paycheck))
		let two = try await control(with: 2)
		#expect(two === three, "the picker is the same one")
		#expect(window.firstResponder === two)
	}

	private static func segments(in view: NSView) -> NSSegmentedControl? {
		view as? NSSegmentedControl ?? view.subviews.lazy.compactMap(segments).first
	}
}
