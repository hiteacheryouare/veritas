import AppKit
import VeritasKit

/// Every window's model, so quitting can save and close each budget first.
@MainActor
final class OpenWorkspaces {
	static let shared = OpenWorkspaces()

	private var models: [WeakWorkspace] = []

	func add(_ model: WorkspaceModel) {
		models.removeAll { $0.model == nil || $0.model === model }
		models.append(WeakWorkspace(model: model))
	}

	/// Saves and closes every open budget, giving up after `limit` so a
	/// file provider that never answers can't keep Veritas from quitting.
	func closeAll(limit: Duration = .seconds(15)) async {
		let open = models.compactMap(\.model)
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			let finished = FirstFinish(continuation)
			Task { @MainActor in
				for model in open { await model.closeBudget() }
				finished.resume()
			}
			Task { @MainActor in
				try? await Task.sleep(for: limit)
				finished.resume()
			}
		}
	}

	private final class FirstFinish {
		private var continuation: CheckedContinuation<Void, Never>?

		init(_ continuation: CheckedContinuation<Void, Never>) {
			self.continuation = continuation
		}

		func resume() {
			continuation?.resume()
			continuation = nil
		}
	}

	private struct WeakWorkspace {
		weak var model: WorkspaceModel?
	}
}

/// Quitting waits for every budget's last save (D85 section 1). Each budget
/// is its own window, never a tab, so View has no tab bar items.
public final class VeritasAppDelegate: NSObject, NSApplicationDelegate {
	public func applicationWillFinishLaunching(_ notification: Notification) {
		NSWindow.allowsAutomaticWindowTabbing = false
		Signposts.launchBegan()
		Task.detached(priority: .utility) { ScratchPanels.sweepLeftovers() }
	}

	public func applicationDidFinishLaunching(_ notification: Notification) {
		AppIconDock.shared.start()
	}

	public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
		Task { @MainActor in
			await OpenWorkspaces.shared.closeAll()
			sender.reply(toApplicationShouldTerminate: true)
		}
		return .terminateLater
	}
}
