#if DEBUG
import Foundation

/// `-VeritasStubOtherMacSaves YES` lets a UI test stand in for another Mac
/// saving the stub budget. The test posts `saved` as a Darwin notification;
/// the open budget then asks for a reload and posts `reloadAsked` each time
/// it does, and the budget the reload opens has the other Mac's account.
final class StubOtherMac: @unchecked Sendable {
	static let saved = "app.veritas.uitest.otherMacSaved"
	static let reloadAsked = "app.veritas.uitest.reloadAsked"
	static let account = StubAccounts.account("othermac", "From the other Mac")

	private let lock = NSLock()
	private var didSave = false
	private var changed: (@Sendable () -> Void)?

	init() {
		CFNotificationCenterAddObserver(
			CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(),
			{ _, observer, _, _, _ in
				guard let observer else { return }
				Unmanaged<StubOtherMac>.fromOpaque(observer).takeUnretainedValue().save()
			},
			Self.saved as CFString, nil, .deliverImmediately
		)
	}

	var hasSaved: Bool { lock.withLock { didSave } }

	func observe(_ changed: @escaping @Sendable () -> Void) {
		lock.withLock { self.changed = changed }
	}

	func askedForReload() {
		CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(Self.reloadAsked as CFString), nil, nil, true)
	}

	private func save() {
		let changed = lock.withLock {
			didSave = true
			return self.changed
		}
		changed?()
	}
}
#endif
