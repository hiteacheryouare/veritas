import Foundation

/// A stored property of a test fake. Every read and write holds a lock, because the fake's `async`
/// methods run off the main actor while the test reads and sets the same state from the main one.
@propertyWrapper
struct Guarded<Value>: @unchecked Sendable {
	private final class Storage: @unchecked Sendable {
		let lock = NSLock()
		var value: Value
		init(_ value: Value) { self.value = value }
	}

	private let storage: Storage

	init(wrappedValue: Value) {
		storage = Storage(wrappedValue)
	}

	var wrappedValue: Value {
		get {
			storage.lock.lock()
			defer { storage.lock.unlock() }
			return storage.value
		}
		nonmutating _modify {
			storage.lock.lock()
			defer { storage.lock.unlock() }
			yield &storage.value
		}
	}
}
