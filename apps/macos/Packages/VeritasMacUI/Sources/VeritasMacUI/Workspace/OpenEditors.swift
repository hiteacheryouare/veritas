import SwiftUI
import VeritasKit

/// The sheets and popovers open anywhere in the app, so an automatic reload
/// waits for them rather than closing what the person is typing in.
@MainActor
final class OpenEditors {
	static let shared = OpenEditors()
	private var popovers = 0

	private init() {
		let center = NotificationCenter.default
		center.addObserver(forName: NSPopover.willShowNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { self.popovers += 1 }
		}
		center.addObserver(forName: NSPopover.didCloseNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { self.popovers = max(0, self.popovers - 1) }
		}
	}

	var isEditing: Bool {
		popovers > 0 || NSApp.windows.contains { $0.attachedSheet != nil }
	}
}

extension View {
	/// The window's automatic reload waits while a sheet or popover is open,
	/// and runs once the last one closes.
	func reloadsWaitForEditors(_ model: WorkspaceModel) -> some View {
		onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { _ in
			Task { await model.editingEnded() }
		}
		.onReceive(NotificationCenter.default.publisher(for: NSPopover.didCloseNotification)) { _ in
			Task { await model.editingEnded() }
		}
		.task {
			let editors = OpenEditors.shared
			model.isEditingElsewhere = { editors.isEditing }
		}
	}
}
