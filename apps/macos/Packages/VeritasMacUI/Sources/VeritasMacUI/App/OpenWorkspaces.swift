import AppKit
import VeritasKit

/// Every window's model, so quitting can save and close each budget first.
@MainActor
final class OpenWorkspaces {
	static let shared = OpenWorkspaces()

	private var models: [WeakWorkspace] = []

	func add(_ model: WorkspaceModel, in window: WindowBox) {
		models.removeAll { $0.model == nil || $0.model === model }
		models.append(WeakWorkspace(model: model, window: window))
	}

	var asksBeforeQuitting: Bool {
		models.contains { $0.model?.asksBeforeQuitting == true }
	}

	/// The Trash may have been emptied since a window last looked, which leaves its budget deleted.
	func lookInTrash(limit: Duration = .seconds(15)) async {
		let trashed = models.compactMap(\.model).filter(\.wasInTrash)
		guard !trashed.isEmpty else { return }
		await Self.within(limit) {
			for model in trashed { await model.retrySave(quietly: true) }
		}
	}

	/// Asks in the window of each deleted budget. `false` as soon as one stays open.
	func agreeToQuit() async -> Bool {
		for open in models {
			guard let model = open.model, model.asksBeforeQuitting else { continue }
			if let window = open.window.window {
				if window.isMiniaturized { window.deminiaturize(nil) }
				NSApp.activate()
				window.makeKeyAndOrderFront(nil)
			}
			guard await model.agreesToQuit() else { return false }
		}
		return true
	}

	/// Saves and closes every open budget, giving up after `limit` so a
	/// file provider that never answers can't keep Veritas from quitting.
	func closeAll(limit: Duration = .seconds(15)) async {
		let open = models.compactMap(\.model)
		await Self.within(limit) {
			for model in open { await model.closeBudget() }
		}
	}

	private static func within(_ limit: Duration, _ work: @escaping @MainActor () async -> Void) async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			let finished = FirstFinish(continuation)
			Task { @MainActor in
				await work()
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
		let window: WindowBox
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

	private var agreedToQuit = false
	/// Tests stand in for this, since the real one ends their process.
	var terminate: @MainActor (NSApplication) -> Void = { $0.terminate(nil) }

	/// A quit that has to ask first is called off and starts again on a yes, since
	/// a window takes no ordinary clicks while macOS waits for the answer to one.
	public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
		let open = OpenWorkspaces.shared
		let agreed = agreedToQuit
		if !agreed, open.asksBeforeQuitting {
			askThenQuit(sender)
			return .terminateCancel
		}
		Task { @MainActor in
			if !agreed {
				await open.lookInTrash()
				if open.asksBeforeQuitting {
					sender.reply(toApplicationShouldTerminate: false)
					return askThenQuit(sender)
				}
			}
			await open.closeAll()
			sender.reply(toApplicationShouldTerminate: true)
		}
		return .terminateLater
	}

	@MainActor private func askThenQuit(_ sender: NSApplication) {
		Task { @MainActor in
			await OpenWorkspaces.shared.lookInTrash()
			guard await OpenWorkspaces.shared.agreeToQuit() else { return }
			// Called from here, `terminate` would wait for an answer with this task holding the main queue, and never get it.
			perform(#selector(quitAsAgreed), with: sender, afterDelay: 0)
		}
	}

	/// The yes is for this quit only, so one that doesn't go through asks again next time.
	@MainActor @objc private func quitAsAgreed(_ sender: NSApplication) {
		agreedToQuit = true
		defer { agreedToQuit = false }
		terminate(sender)
	}
}
