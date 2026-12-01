import Observation
import SwiftUI

/// Keeps a stepped sheet's height at the old step's while the old step fades
/// out, then lets it snap once to the new step's (design/motion.md, Sheets).
/// The hold is a floor, so a taller step still takes its height at once.
@MainActor @Observable
public final class StepHeightHold {
	public private(set) var floor: CGFloat?
	private var settled: CGFloat = 0
	private var release: Task<Void, Never>?

	public init() {}

	/// The height of the content as it lays out. Ignored while a hold is running,
	/// because the outgoing and incoming steps overlap then.
	public func measured(_ height: CGFloat) {
		if floor == nil { settled = height }
	}

	public func stepChanged(holdingFor duration: Duration) {
		release?.cancel()
		floor = settled
		release = Task { [weak self] in
			try? await Task.sleep(for: duration)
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

	func body(content: Content) -> some View {
		content
			.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hold.measured($0) }
			.frame(minHeight: hold.floor, alignment: .topLeading)
			.onChange(of: value) {
				hold.stepChanged(holdingFor: .seconds(Motion.leave.duration(reduceMotion: reduceMotion) * Motion.timeScale))
			}
	}
}
