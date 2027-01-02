import AppKit
import VeritasCore
import VeritasDesign
import VeritasKit

/// A card's number or PIN on the clipboard: for this Mac only, marked so clipboard managers leave it
/// out, and gone after a minute or when Veritas quits, unless something else was copied since.
@MainActor
final class PrivateClipboard {
	static let shared = PrivateClipboard()
	static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

	private let pasteboard: NSPasteboard
	private let lifetime: Duration
	private var ours: Int?
	private var expiry: Task<Void, Never>?
	private var quitting: NSObjectProtocol?

	init(pasteboard: NSPasteboard = .general, lifetime: Duration = .seconds(60)) {
		self.pasteboard = pasteboard
		self.lifetime = lifetime
	}

	func copy(_ text: String) {
		pasteboard.prepareForNewContents(with: .currentHostOnly)
		pasteboard.setString(text, forType: .string)
		pasteboard.setString("", forType: Self.concealed)
		ours = pasteboard.changeCount
		quitting = quitting ?? NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
			MainActor.assumeIsolated { self?.clear() }
		}
		expiry?.cancel()
		expiry = Task { [weak self, lifetime] in
			try? await Task.sleep(for: lifetime)
			if !Task.isCancelled { self?.clear() }
		}
	}

	func clear() {
		if ours == pasteboard.changeCount { pasteboard.clearContents() }
		ours = nil
	}
}

extension WorkspaceModel {
	/// Copies a number or PIN, asking for the card password first when they're locked. A menu has no
	/// row to say it in when one can't be read, so `fromMenu` says it in an alert.
	func copyCardDetail(_ field: CardDetailField, of cardID: String, toasts: ToastCenter?, fromMenu: Bool) async {
		guard let text = await cardSecrets.read(field, on: cardID) else {
			if fromMenu, cardSecrets.isDamaged(field, on: cardID) { present(CardDetailsError.Damaged) }
			return
		}
		PrivateClipboard.shared.copy(text)
		toasts?.show(WalletFormWords.copied(pin: field == .pin), icon: .copied)
	}
}
