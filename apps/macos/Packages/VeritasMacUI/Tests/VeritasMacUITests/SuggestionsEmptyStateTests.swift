import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// With nothing from an AI app yet, Suggestions is one empty state: no empty
/// list and hairline beside it. Its line names the AI app it means.
@MainActor
@Suite(.serialized)
struct SuggestionsEmptyStateTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	@Test func nothingYetIsOneEmptyStateWithNoList() async throws {
		try await withAllFeaturesBudget { workspace in
			let frames = Frames()
			let host = NSHostingView(rootView: SuggestionsPage(workspace: workspace)
				.environment(\.frameReported) { id, frame in frames.byID[id] = frame }
				.frame(width: 1028, height: 700))
			let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 1028, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			window.contentView = host
			defer { window.close() }
			for _ in 0..<250 where frames.byID["suggestions.empty"] == nil {
				host.layoutSubtreeIfNeeded()
				try await Task.sleep(for: .milliseconds(20))
			}
			let empty = try #require(frames.byID["suggestions.empty"], "the empty state shows")
			#expect(frames.byID["suggestions.list"] == nil, "no empty list beside it")
			#expect(abs(empty.midX - 514) < 1, "the empty state is centred in the page: \(empty)")
		}
	}

	@Test func theEmptyLineSaysWhatItMeans() {
		#expect(MagicMoneyWords.emptyLine.hasPrefix("Ask your AI app"))
		#expect(!MagicMoneyWords.emptyLine.contains("—"))
	}

	/// AGENTS.md's glossary: Suggestions are approved or dismissed.
	@Test func aSuggestionIsApprovedOrDismissedNeverDeclined() {
		#expect(MagicMoneyWords.emptyLine.hasSuffix("for you to approve or dismiss."))
		#expect(MagicMoneyWords.dismiss == "Dismiss")
		#expect(ProposalWords.state(.rejected) == "Dismissed")
		for line in [MagicMoneyWords.emptyLine, MagicMoneyWords.dismiss, ProposalWords.state(.rejected) ?? ""] {
			#expect(!line.localizedCaseInsensitiveContains("declin"), "\(line)")
		}
	}
}
