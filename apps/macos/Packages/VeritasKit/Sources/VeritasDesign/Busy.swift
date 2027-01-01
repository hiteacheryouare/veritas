import SwiftUI

/// The one timer behind every waiting state: nothing for `delay`, then `isShown`, held for at least
/// `Motion.Duration.busyMinimum` so it never blinks. `says` is spoken once the wait is a long one.
private struct BusyGate: ViewModifier {
	let isBusy: Bool
	let delay: Double
	let says: String?
	@Binding var isShown: Bool
	@State private var shownAt: ContinuousClock.Instant?
	@State private var hasSpoken = false

	func body(content: Content) -> some View {
		content.task(id: isBusy) {
			if isBusy {
				if !isShown {
					guard await wait(delay) else { return }
					shownAt = .now
					Motion.perform(.fast) { isShown = true }
				}
				guard let says, !hasSpoken, await wait(Motion.Duration.loadingLineDelay - delay) else { return }
				hasSpoken = true
				AccessibilityNotification.Announcement(says).post()
			} else if isShown {
				if let shownAt {
					let left = .seconds(Motion.Duration.busyMinimum) - (.now - shownAt)
					if left > .zero, (try? await Task.sleep(for: left)) == nil { return }
				}
				Motion.perform(.fast) { isShown = false }
				if hasSpoken { AccessibilityNotification.Announcement("Done").post() }
				hasSpoken = false
			}
		}
	}

	private func wait(_ seconds: Double) async -> Bool {
		(try? await Task.sleep(for: .seconds(max(seconds, 0)))) != nil
	}
}

extension View {
	public func busyGate(_ isBusy: Bool, after delay: Double = Motion.Duration.readyGate, says: String? = nil, shows isShown: Binding<Bool>) -> some View {
		modifier(BusyGate(isBusy: isBusy, delay: delay, says: says, isShown: isShown))
	}
}

/// The small spinner for fields, rows, buttons and card headers. Without a label VoiceOver skips it.
public struct WorkingMark: View {
	let label: String?

	public init(_ label: String? = nil) {
		self.label = label
	}

	public var body: some View {
		ProgressView()
			.controlSize(.small)
			.accessibilityLabel(label ?? "")
			.accessibilityHidden(label == nil)
	}
}

/// Determinate progress on `track` (design/components.md, Loading).
public struct ProgressBar: View {
	let fraction: Double
	let height: CGFloat

	public init(_ fraction: Double, height: CGFloat = Size.bar) {
		self.fraction = min(max(fraction, 0), 1)
		self.height = height
	}

	public var body: some View {
		GeometryReader { proxy in
			ZStack(alignment: .leading) {
				Capsule().fill(Color.track)
				Capsule()
					.fill(Color.tone(.accent, .mark))
					.frame(width: max(proxy.size.width * fraction, Size.bar))
					.motion(.settle, value: fraction)
			}
		}
		.frame(height: height)
		.accessibilityRepresentation { ProgressView(value: fraction) }
	}
}

/// Content that appears only once a wait is long enough to notice.
public struct WhenBusy<Content: View>: View {
	let isBusy: Bool
	@ViewBuilder let content: () -> Content
	@State private var isShown = false

	public init(_ isBusy: Bool, @ViewBuilder content: @escaping () -> Content) {
		self.isBusy = isBusy
		self.content = content
	}

	public var body: some View {
		ZStack {
			if isShown { content() }
		}
		.busyGate(isBusy, shows: $isShown)
	}
}

/// A button that shows a spinner where its title was once its work takes long enough to notice.
public struct BusyButton: View {
	let title: String
	let role: ButtonRole?
	let isBusy: Bool
	let action: () -> Void
	@State private var isShown = false

	public init(_ title: String, role: ButtonRole? = nil, isBusy: Bool, action: @escaping () -> Void) {
		self.title = title
		self.role = role
		self.isBusy = isBusy
		self.action = action
	}

	public var body: some View {
		Button(role: role, action: action) { Text(title).opacity(isShown ? 0 : 1) }
			.accessibilityLabel(title)
			.disabled(isBusy)
			.overlay { if isShown { WorkingMark() } }
			.busyGate(isBusy, shows: $isShown)
	}
}

extension View {
	/// Old figures dim, with a spinner above them, while new ones are on the way. Nothing is ever blanked.
	public func dimsWhileReloading(_ isReloading: Bool) -> some View {
		modifier(DimsWhileReloading(isReloading: isReloading))
	}
}

private struct DimsWhileReloading: ViewModifier {
	let isReloading: Bool
	@State private var isShown = false

	func body(content: Content) -> some View {
		content
			.opacity(isShown ? Motion.Duration.staleOpacity : 1)
			.overlay(alignment: .topTrailing) {
				if isShown { WorkingMark("Updating").padding(Spacing.s4) }
			}
			.busyGate(isReloading, after: Motion.Duration.staleDelay, shows: $isShown)
	}
}
