import AppKit

public extension NSWindow {
	// Quirk: AppKit beeps for every repeat of a held key that nothing takes. This leaves only the first beep.
	func silenceHeldKeys() {
		let chain = Array(sequence(first: self as NSResponder, next: \.nextResponder))
		guard !chain.contains(where: { $0 is HeldKeySilence }) else { return }
		chain.last?.nextResponder = HeldKeySilence.shared
	}
}

private final class HeldKeySilence: NSResponder {
	static let shared = HeldKeySilence()

	override func keyDown(with event: NSEvent) {
		guard !event.isARepeat else { return }
		if let window = event.window { window.noResponder(for: #selector(keyDown(with:))) } else { super.keyDown(with: event) }
	}
}
