import Foundation

/// The budget's card password as it was typed, in a type that never prints it
/// (contracts/ffi.md, Wallet).
public struct CardPassword: Sendable {
	let text: String

	public init(typed: String) {
		text = typed
	}
}

extension CardPassword: CustomStringConvertible, CustomReflectable {
	public var description: String { "CardPassword" }
	public var customMirror: Mirror { Mirror(self, children: []) }
}
