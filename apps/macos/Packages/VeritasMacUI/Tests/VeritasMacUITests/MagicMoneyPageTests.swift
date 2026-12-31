import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Magic Money's one page (design/layouts.md §4): connecting leads until a
/// suggestion has arrived, then the suggestions do.
@MainActor
@Suite(.serialized)
struct MagicMoneyPageTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	private func page(_ workspace: WorkspaceModel, width: CGFloat = 1028, height: CGFloat = 1600, level: ExperienceLevel = .some, until ready: (Frames) -> Bool, _ body: (Frames) throws -> Void) async throws {
		let frames = Frames()
		let host = NSHostingView(rootView: MagicMoneyScreen(workspace: workspace)
			.environment(\.frameReported) { id, frame in frames.byID[id] = frame }
			.environment(\.experienceLevel, level)
			.frame(width: width, height: height))
		let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		for _ in 0..<250 where !ready(frames) {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		try body(frames)
	}

	@Test func theFirstRunIsConnectingThenTheSnapshotAndNoEmptyInbox() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(workspace.bridge != nil, "an open budget has the AI app bridge")
			try await page(workspace, until: { $0.byID["bridge.row"] != nil && $0.byID["magicMoney.snapshot"] != nil }) { frames in
				let row = try #require(frames.byID["bridge.row"], "the switch is a plain row in the card")
				let heading = try #require(frames.byID["connect.heading"])
				let snapshot = try #require(frames.byID["magicMoney.snapshot"])
				#expect(abs(row.minX - heading.minX) < 0.5, "the row starts at \(row.minX), the heading at \(heading.minX)")
				#expect(heading.minY < snapshot.minY)
				#expect(frames.byID["suggestions.empty"] == nil)
			}
		}
	}

	@Test func aSuggestionThatArrivedLeadsThePageAndItsCardFitsTheColumn() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.change { try await $0.importProposal(text: try await Self.reply(for: workspace), source: .paste) } != nil)
			for width in [CGFloat(674), 1028, 1188] {
				try await page(workspace, width: width, until: { $0.byID["suggestion.card.c1"] != nil && $0.byID["connect.heading"] != nil }) { frames in
					let card = try #require(frames.byID["suggestion.card.c1"])
					let heading = try #require(frames.byID["connect.heading"])
					#expect(card.maxY < heading.minY, "what waits comes before connecting")
					#expect(card.width <= Size.conversation + 0.5 && card.minX >= Spacing.s5 - 0.5 && card.maxX <= width - Spacing.s5 + 0.5, "\(width): \(card)")
				}
			}
		}
	}

	@Test func changesThatShareACardFitTheColumn() async throws {
		try await withAllFeaturesBudget { workspace in
			let month = try #require(await workspace.budgetMonth(Month(year: 2026, month: 11)))
			let groceries = try #require(month.groups.lazy.flatMap(\.envelopes).first { $0.id == TakeoverJourneyTests.groceries }).budgeted
			let more = """
			, { "id": "c2", "op": "budget.move", "month": "2026-11", "from": { "categoryId": "0c2998b7-d4f3-42d6-aca6-ef72ed399ca8" }, "to": { "categoryId": "fffcd498-80e7-4984-b378-87cee6b5625c" }, "amount": "1.00", "reason": "Dining out needs it more." }
			"""
			let text = try await Self.reply(for: workspace, amount: String(format: "%lld.%02lld", (groceries + 100) / 100, (groceries + 100) % 100), more: more)
			try #require(await workspace.change { try await $0.importProposal(text: text, source: .paste) } != nil)
			for width in [CGFloat(674), 1188] {
				try await page(workspace, width: width, until: { $0.byID["suggestion.group.c1"] != nil }) { frames in
					let card = try #require(frames.byID["suggestion.group.c1"])
					#expect(card.width <= Size.conversation + 0.5 && card.minX >= Spacing.s5 - 0.5 && card.maxX <= width - Spacing.s5 + 0.5, "\(width): \(card)")
					#expect(frames.byID["suggestion.card.c1"] == nil && frames.byID["suggestion.card.c2"] == nil, "a change is on one card")
				}
			}
		}
	}

	@Test func detailsStartOpenOnlyForSomeoneExperienced() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(await workspace.change { try await $0.importProposal(text: try await Self.reply(for: workspace), source: .paste) } != nil)
			DetailsKind.forgetChoices()
			var heights: [ExperienceLevel: CGFloat] = [:]
			for level in ExperienceLevel.allCases {
				try await page(workspace, level: level, until: { $0.byID["suggestion.card.c1"] != nil }) { frames in
					heights[level] = try #require(frames.byID["suggestion.card.c1"]).height
				}
			}
			let (new, some, experienced) = (try #require(heights[.new]), try #require(heights[.some]), try #require(heights[.experienced]))
			#expect(new == some)
			#expect(experienced > some + Spacing.s3, "\(experienced) and \(some)")
		}
	}

	@Test func onlyADoubleClicksSecondClickIsARepeat() throws {
		func click(_ count: Int) throws -> NSEvent {
			try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 100, windowNumber: 0, context: nil, eventNumber: 0, clickCount: count, pressure: 0))
		}
		let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 100, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
		#expect(NSEvent.isRepeatClick(try click(2), now: 100.01))
		#expect(!NSEvent.isRepeatClick(try click(1), now: 100.01))
		#expect(!NSEvent.isRepeatClick(try click(2), now: 110), "a later VoiceOver press isn't that click")
		#expect(!NSEvent.isRepeatClick(key, now: 100.01))
		#expect(!NSEvent.isRepeatClick(nil))
	}

	/// AGENTS.md's glossary: Suggestions are approved or dismissed.
	@Test func aSuggestionIsApprovedOrDismissedNeverDeclined() {
		#expect(ProposalWords.state(.rejected) == "Dismissed")
		for line in [MagicMoneyWords.emptyLine, MagicMoneyWords.dismiss, MagicMoneyWords.dismissAll, ProposalWords.dismissed, ProposalWords.state(.rejected) ?? ""] {
			#expect(!line.localizedCaseInsensitiveContains("declin"), "\(line)")
		}
	}

	/// An envelope this budget has, renamed long, with figures wide enough to test the column.
	private static func reply(for workspace: WorkspaceModel, amount: String = "1234567.89", more: String = "") async throws -> String {
		let groceries = TakeoverJourneyTests.groceries
		_ = await workspace.perform(.renameCategory(categoryId: groceries, name: "Groceries, household supplies and everything from the corner shop"))
		let asOf = Date().ISO8601Format()
		let export = try #require(try await workspace.quietly { try await $0.aiSnapshot(aiSnapshotDefaults(), today: WorkspaceModel.today(), asOf: asOf) })
		let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(export.json.utf8)) as? [String: Any])
		let budgetId = try #require(snapshot["budgetId"] as? String)
		return """
		{
		  "format": "veritas.proposal", "version": 1,
		  "basedOn": { "budgetId": "\(budgetId)", "asOf": "\(asOf)" },
		  "title": "Raise groceries",
		  "changes": [
		    { "id": "c1", "op": "budget.set", "month": "2026-11", "category": { "categoryId": "\(groceries)", "name": "Groceries" }, "amount": "\(amount)", "reason": "You spent more than you budgeted on groceries in each of the last three months, so this gives that envelope enough to last." }\(more)
		  ]
		}
		"""
	}
}
