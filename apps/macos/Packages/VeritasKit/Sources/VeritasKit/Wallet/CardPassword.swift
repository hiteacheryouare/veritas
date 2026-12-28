import Foundation

/// The budget's card password as the core takes it. "é" can be typed as one
/// character or two, and only one of the two opens what the other one locked,
/// so every typed password goes through here (contracts/ffi.md, Wallet).
public struct CardPassword: Sendable {
	let text: String

	public init(typed: String) {
		text = typed.precomposedStringWithCanonicalMapping
	}
}

extension CardPassword: CustomStringConvertible, CustomReflectable {
	public var description: String { "CardPassword" }
	public var customMirror: Mirror { Mirror(self, children: []) }
}
