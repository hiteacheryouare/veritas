import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// Connect's access switch sits in its card as a plain row, lined up with the
/// card's heading, not in a grouped box of its own (cards never nest).
@MainActor
@Suite(.serialized)
struct ConnectCardTests {
	@MainActor final class Frames {
		var byID: [String: CGRect] = [:]
	}

	@Test func theSwitchRowLinesUpWithTheCardsHeading() async throws {
		try await withAllFeaturesBudget { workspace in
			try #require(workspace.bridge != nil, "an open budget has the AI app bridge")
			let frames = Frames()
			let host = NSHostingView(rootView: ConnectPage(workspace: workspace)
				.environment(\.frameReported) { id, frame in frames.byID[id] = frame }
				.frame(width: 1028, height: 800))
			let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 1028, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			window.contentView = host
			defer { window.close() }
			for _ in 0..<150 where frames.byID["bridge.row"] == nil || frames.byID["connect.heading"] == nil {
				host.layoutSubtreeIfNeeded()
				try await Task.sleep(for: .milliseconds(20))
			}
			let row = try #require(frames.byID["bridge.row"], "Connect shows the switch as a plain row")
			let heading = try #require(frames.byID["connect.heading"])
			#expect(abs(row.minX - heading.minX) < 0.5, "the row starts at \(row.minX), the heading at \(heading.minX)")
		}
	}
}
