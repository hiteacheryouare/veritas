import AppKit
import Observation
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
import VeritasTestSupport
@testable import VeritasMacUI

/// A person drags a three-month Budget window down to the minimum on a budget
/// whose names and groups push the one-month page wide, then drags it back.
/// The page counts its months from its own width, so a one-month page wider
/// than the minimum window leaves widens its pane, counts two, shrinks back
/// and counts one again, reading the months on every flip.
@MainActor
@Suite(.serialized)
struct BudgetNarrowingRealBudgetTests {
	enum Shape: String, CaseIterable, CustomTestStringConvertible {
		case asImported
		case longNamesManyGroups

		var testDescription: String { rawValue }

		static let longWord = "Supercalifragilisticexpialidociousandthensomemoreletters"

		var sql: String {
			switch self {
			case .asImported:
				return "SELECT 1"
			case .longNamesManyGroups:
				return """
				UPDATE categories SET name = name || ' \(Self.longWord) for the long weekend trips and everything else';
				UPDATE category_groups SET name = name || ' \(Self.longWord) and a group name that keeps going';
				WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 15)
				INSERT INTO category_groups (id, name, is_income, sort_order, tombstone, hidden)
				SELECT 'cowboy-group-' || i, 'Group ' || i || ' \(Self.longWord) with more words after it', 0, 900000 + i * 1000, 0, 0 FROM n;
				WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 15),
				k(j) AS (SELECT 1 UNION ALL SELECT j + 1 FROM k WHERE j < 4)
				INSERT INTO categories (id, name, is_income, cat_group, sort_order, tombstone, hidden)
				SELECT 'cowboy-envelope-' || i || '-' || j, 'Envelope ' || i || '.' || j || ' \(Self.longWord)', 0, 'cowboy-group-' || i, j * 1000, 0, 0 FROM n, k;
				INSERT INTO category_mapping (id, transferId) SELECT id, id FROM categories WHERE id LIKE 'cowboy-envelope-%';
				"""
			}
		}
	}

	@Test(arguments: Shape.allCases, [true, false])
	func narrowingToTheMinimumSettlesOnOneMonthAndWideningBringsThemBack(shape: Shape, bars: Bool) async throws {
		let saved = AppPreferences.store.object(forKey: BudgetPreferences.showsBarsKey)
		AppPreferences.store.set(bars, forKey: BudgetPreferences.showsBarsKey)
		defer { AppPreferences.store.set(saved, forKey: BudgetPreferences.showsBarsKey) }

		try await withBudget(shape) { workspace in
			let minimum = WorkspaceWindow.minimumSize.width
			let probe = try NarrowingProbe(workspace: workspace, width: 1280, height: 800)
			defer { probe.close() }

			#expect(try await probe.settle() == 3, "the default window: \(probe.path)")

			let narrowed = try await probe.resize(to: minimum)
			#expect(narrowed.shown == 1, "narrowed to \(Int(minimum)): \(probe.path)")
			#expect(probe.width == minimum, "the window stayed at the minimum: \(probe.path)")
			#expect(Self.isStrictlyMonotone(narrowed.counts, by: >), "narrowing only ever fits fewer months; each turn back is a read: \(narrowed.counts), \(probe.path)")

			let held = try await probe.counts(over: .milliseconds(1_500))
			#expect(held.isEmpty, "after settling the month count changed to \(held), each one a read: \(probe.path)")
			#expect(probe.width == minimum, "the window held still: \(probe.path)")

			let two = try await probe.resize(to: 1100)
			#expect(two.shown == 2, "widened to 1100: \(probe.path)")
			#expect(Self.isStrictlyMonotone(two.counts, by: <), "widening only ever fits more months: \(two.counts), \(probe.path)")
			let three = try await probe.resize(to: 1280)
			#expect(three.shown == 3, "widened to 1280: \(probe.path)")
			#expect(Self.isStrictlyMonotone(three.counts, by: <), "widening only ever fits more months: \(three.counts), \(probe.path)")
			#expect(probe.width == 1280, "\(probe.path)")
		}
	}

	/// Each count the page fit, in order: a page that turns back reads its months again.
	static func isStrictlyMonotone(_ counts: [Int], by order: (Int, Int) -> Bool) -> Bool {
		zip(counts, counts.dropFirst()).allSatisfy { order($0, $1) }
	}

	private func withBudget(_ shape: Shape, _ body: (WorkspaceModel) async throws -> Void) async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-narrowing-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let (library, panels) = RealBudgets.library(in: budgets)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels, preferences: InMemoryDefaults())
		workspace.chooseMonthCount(nil)
		let edited = try RealBudgets.actualZip(RealBudgets.fixture("all-features"), editedWith: shape.sql, in: budgets)
		await workspace.importActualZip(edited)
		try #require(workspace.phase == .open)
		do {
			workspace.go(to: .screen(.budget))
			try await body(workspace)
		} catch {
			await workspace.closeBudget()
			throw error
		}
		await workspace.closeBudget()
	}
}

/// The whole window hosted offscreen the way MonthsWindowProbe hosts it, on any open workspace.
@MainActor
private final class NarrowingProbe {
	private final class FixedSizeWindow: NSWindow {
		override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
	}

	private let window: FixedSizeWindow
	private let workspace: WorkspaceModel
	private let suite = TestDefaults.suite("veritas-cowboy-narrowing")
	private let height: CGFloat
	private(set) var path: [String] = []

	init(workspace: WorkspaceModel, width: CGFloat, height: CGFloat) throws {
		_ = NSApplication.shared
		self.workspace = workspace
		self.height = height
		let defaults = try #require(UserDefaults(suiteName: suite))
		window = FixedSizeWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
		window.animationBehavior = .none
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.ignoresMouseEvents = true
		let view = WorkspaceView(model: workspace, tour: GuidedTour(defaults: defaults))
			.frame(minWidth: WorkspaceWindow.minimumSize.width, minHeight: WorkspaceWindow.minimumSize.height)
		let hosting = NSHostingController(rootView: view)
		hosting.sizingOptions = [.minSize]
		window.contentViewController = hosting
		window.setContentSize(NSSize(width: width, height: height))
		window.orderFront(nil)
	}

	var width: CGFloat { window.frame.width }

	/// Resizes the window as a drag of its edge ends, and returns the month count it
	/// settles on with every count the page fit on the way, however briefly.
	func resize(to width: CGFloat) async throws -> (shown: Int, counts: [Int]) {
		let changes = ChangeLog()
		changes.watch(workspace)
		window.setContentSize(NSSize(width: width, height: height))
		let shown = try await settle()
		changes.stop()
		return (shown, changes.values)
	}

	func close() {
		window.close()
		UserDefaults().removePersistentDomain(forName: suite)
	}

	private var shown: Int {
		BudgetMonthCount.shown(fitting: workspace.fittingMonthCount, chosen: workspace.chosenMonthCount)
	}

	/// The month count once it and the window's width have held for ten frames.
	func settle() async throws -> Int {
		var last: (Int, CGFloat)?
		var held = 0
		for _ in 0..<300 where held < 10 {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
			let now = (shown, width)
			let step = "\(Int(now.1)) \(now.0)mo"
			if path.last != step { path.append(step) }
			held = last.map { $0 == now } == true ? held + 1 : 0
			last = now
		}
		try #require(held >= 10, "the page settles: \(path.suffix(8))")
		return shown
	}

	/// Every value the fitting month count took over `duration`, however briefly.
	func counts(over duration: Duration) async throws -> [Int] {
		let changes = ChangeLog()
		changes.watch(workspace)
		let end = ContinuousClock.now + duration
		while ContinuousClock.now < end {
			try await Task.sleep(for: .milliseconds(20))
			window.layoutIfNeeded()
		}
		changes.stop()
		return changes.values
	}
}

@MainActor
private final class ChangeLog {
	private(set) var values: [Int] = []
	private var stopped = false

	func watch(_ workspace: WorkspaceModel) {
		withObservationTracking {
			_ = workspace.fittingMonthCount
		} onChange: { [weak self, weak workspace] in
			Task { @MainActor in
				guard let self, let workspace, !self.stopped else { return }
				self.values.append(workspace.fittingMonthCount)
				self.watch(workspace)
			}
		}
	}

	func stop() { stopped = true }
}
