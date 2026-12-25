import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The reconcile bar holds together at every page width from the minimum
/// window's 674 up: its groups drop onto new lines instead of squeezing, so a
/// label never breaks mid-word, a figure never wraps and a button never
/// truncates.
@MainActor
struct ReconcileBarFitTests {
	nonisolated static let minimumPage = 674.0

	@Test func theNarrowestWidthIsWhatTheMinimumWindowLeavesThePage() {
		#expect(abs(Self.minimumPage - (WorkspaceWindow.minimumSize.width - Size.sidebar - 1)) < 0.5)
	}

	@Test(arguments: [minimumPage, 820, 1028, 1500])
	func everyWordAndFigureDrawsWhole(width: Double) async throws {
		let (model, texts) = try await drawn(account: "checking", updateValue: nil, width: width)
		let result = try #require(model.result)
		let whole = ["Statement balance", "Check", "Cleared", "Difference", "Add Adjustment", "Finish", "Cancel",
		             MoneyFormat().amount(result.cleared), MoneyFormat().amount(result.difference)]
		for word in whole {
			#expect(texts.contains { $0.contains(word) }, "\(word) at \(Int(width)): \(texts)")
		}
		#expect(!texts.contains { $0.contains("…") }, "nothing truncates at \(Int(width)): \(texts)")
	}

	@Test func aValuedAccountsHintStillWrapsBelowAtTheMinimum() async throws {
		let (_, texts) = try await drawn(account: "brokerage", updateValue: {}, width: Self.minimumPage)
		#expect(texts.contains { $0.contains("Update Value…") }, "\(texts)")
		#expect(texts.contains { $0.contains("Statement balance") } && texts.contains { $0.contains("Finish") }, "\(texts)")
		let hint = texts.filter { ReconcileBar.valueHint.contains($0) && $0.count > 3 }.joined(separator: " ")
		#expect(hint == ReconcileBar.valueHint, "the hint wraps at word breaks: \(texts)")
	}

	@Test func groupsShareALineWhenTheyFit() {
		let sizes = [CGSize(width: 380, height: 28), CGSize(width: 316, height: 20), CGSize(width: 287, height: 28)]
		let frames = ReflowLines.frames(for: sizes, width: 1200, spacing: 16, lineSpacing: 8)
		#expect(Set(frames.map(\.midY)) == [14])
		#expect(frames[2].maxX == 1200, "the actions keep to the trailing edge")
	}

	@Test func aGroupThatDoesntFitStartsTheNextLine() {
		let sizes = [CGSize(width: 380, height: 28), CGSize(width: 316, height: 20), CGSize(width: 287, height: 28)]
		let two = ReflowLines.frames(for: sizes, width: 626, spacing: 16, lineSpacing: 8)
		#expect(two[0].minY == 0 && two[1].minY == 36 + 4 && two[2].minY == 36, "\(two)")
		#expect(two[1].minX == 0 && two[2].maxX == 626, "\(two)")
		let three = ReflowLines.frames(for: sizes, width: 500, spacing: 16, lineSpacing: 8)
		#expect(three.map(\.minY) == [0, 36, 64], "\(three)")
		#expect(three[2].maxX == 500, "\(three)")
		for frames in [two, three] {
			#expect(frames.allSatisfy { $0.minX >= 0 }, "\(frames)")
			for (a, b) in zip(frames, frames.dropFirst()) {
				#expect(!a.intersects(b), "\(a) and \(b)")
			}
		}
	}

	private func drawn(account: String, updateValue: (() -> Void)?, width: Double) async throws -> (ReconcileModel, [String]) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = ReconcileModel(workspace: workspace, accountID: account)
		await model.check(1)
		try #require(model.result.map { $0.difference != 0 } == true, "a difference to fix")
		let bar = ReconcileBar(model: model, format: MoneyFormat(), updateValue: updateValue) {}
		return (model, try DrawnText.texts(in: bar, size: CGSize(width: width, height: 240)))
	}
}
