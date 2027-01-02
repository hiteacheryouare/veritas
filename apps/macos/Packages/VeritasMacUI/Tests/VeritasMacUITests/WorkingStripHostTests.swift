import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// The strip tells the undo toast how much room it takes, and gives it back when it goes.
@MainActor
struct WorkingStripHostTests {
	private func until(_ isDone: () -> Bool) async throws {
		for _ in 0..<500 where !isDone() { try await Task.sleep(for: .milliseconds(10)) }
		try #require(isDone())
	}

	@Test func theToastRisesWhileTheStripIsThereAndComesBackDown() async throws {
		let (jobs, room) = (WorkingJobs(timing: .init(noticeable: .zero, minimum: .zero, saved: .seconds(60))) { _ in }, StripRoom())
		let host = NSHostingView(rootView: WorkingStripHost(jobs: jobs, room: room).frame(width: 900, height: 600).veritasRootTint())
		host.frame.size = CGSize(width: 900, height: 600)
		let window = ParkedWindow.park(host, appearance: .aqua)
		defer { window.remove() }
		try await until { room.height == 0 && room.lift == 0 }

		let job = jobs.begin("Exporting Home Budget", canCancel: true)
		try await until { room.height >= Size.controlLarge }
		#expect(room.lift == room.height + Spacing.s2)
		let plain = room.height
		jobs.end(job)
		try await until { room.lift == 0 }

		jobs.show(WorkingJobs.Saved(URL(filePath: "/tmp/Statement.pdf"), page: .init(picture: nil, budget: "Home", year: "2026")))
		try await until { room.height >= SealedPage.size.height }
		#expect(room.height > plain)
	}
}
