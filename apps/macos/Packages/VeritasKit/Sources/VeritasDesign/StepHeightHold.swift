import Observation
import SwiftUI

/// Keeps a stepped sheet's height at the old step's while the old step fades
/// out, then lets it snap once to the new step's (design/motion.md, Sheets).
/// The hold is a floor, so a taller step still takes its height at once.
/// SwiftUI reports the new height before any `onChange` of the step runs, so the
/// hold starts from the geometry change, which carries the old height too.
@MainActor @Observable
public final class StepHeightHold {
	public private(set) var floor: CGFloat?
	private(set) var release: Task<Void, Never>?
	private let wait: @Sendable (Duration) async -> Void

	public convenience init() {
		self.init(wait: { try? await Task.sleep(for: $0) })
	}

	init(wait: @escaping @Sendable (Duration) async -> Void) {
		self.wait = wait
	}

	/// A step took `new` height where the last one had `old`. Only a shorter step is
	/// held, at the outgoing height. A second change mid-hold keeps the taller one covered.
	public func stepChanged(from old: CGFloat, to new: CGFloat, holdingFor duration: Duration) {
		guard old > new, duration > .zero else { return }
		release?.cancel()
		floor = max(floor ?? 0, old)
		release = Task { [weak self, wait] in
			await wait(duration)
			guard !Task.isCancelled else { return }
			self?.drop()
		}
	}

	private func drop() {
		var transaction = Transaction()
		transaction.disablesAnimations = true
		withTransaction(transaction) { floor = nil }
	}
}

public extension View {
	/// While this view's content changes with `value` (a sheet's step), holds its
	/// height for as long as `Motion.leave` takes, so the outgoing step is never clipped.
	func holdsHeight<Value: Equatable>(whileChanging value: Value) -> some View {
		modifier(HoldsHeightModifier(value: value))
	}
}

private struct HoldsHeightModifier<Value: Equatable>: ViewModifier {
	let value: Value
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hold = StepHeightHold()
	@State private var measuredValue: Value?

	func body(content: Content) -> some View {
		content
			.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { old, new in
				defer { measuredValue = value }
				guard let measuredValue, measuredValue != value else { return }
				hold.stepChanged(from: old, to: new, holdingFor: .seconds(Motion.leave.duration(reduceMotion: reduceMotion) * Motion.timeScale))
			}
			.frame(minHeight: hold.floor, alignment: .topLeading)
	}
}
