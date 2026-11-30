import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// The launch logo over the whole window (design/motion.md, launch). It plays
/// its clock, holds while the budget is still opening, then moves into the
/// empty state's lockup or, when a budget opened, grows and fades as the
/// budget arrives. A click or key press skips it.
struct LaunchSplashView: View {
	let splash: LaunchSplash
	/// Where the empty state draws its lockup, in global coordinates, or
	/// `nil` when the window hands off to an open budget.
	let target: CGRect?

	@State private var progress = 0.0
	@State private var handoff = 0.0
	@State private var events: Any?

	/// The lockup spans about this much of the window's width.
	static let widthShare = 0.7

	var body: some View {
		GeometryReader { proxy in
			let frame = proxy.frame(in: .global)
			let capHeight = Self.capHeight(fitting: proxy.size)
			let moves = splash.style != .fade
			ZStack {
				LinearGradient(colors: [.brand, .brandDeep], startPoint: .top, endPoint: .bottom)
				lockup(capHeight: capHeight)
					.foregroundStyle(.textOnBrand)
					.scaleEffect(moves ? 1 + (Self.endScale(capHeight: capHeight, target: target) - 1) * handoff : 1)
					.offset(moves ? Self.endOffset(from: frame, to: target) * handoff : .zero)
			}
			.opacity(target == nil || !moves ? 1 - handoff : 1)
		}
		.ignoresSafeArea()
		.environment(\.colorScheme, .dark)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Veritas")
		.accessibilityIdentifier("launchSplash")
		.onAppear(perform: play)
		.onDisappear(perform: stopListening)
		.onChange(of: splash.stage) { _, stage in
			if stage == .handingOff { handOff() }
		}
	}

	/// With Reduce Motion the still lockup only fades.
	@ViewBuilder
	private func lockup(capHeight: CGFloat) -> some View {
		switch splash.style {
		case .drawOn: LaunchLockup(style: .drawOn, progress: progress, capHeight: capHeight)
		case .appear: LaunchLockup(style: .appear, progress: progress, capHeight: capHeight)
		case .fade: VeritasLockup(capHeight: capHeight).opacity(progress)
		}
	}

	private var clock: Motion {
		splash.style == .drawOn ? .launchDrawOn : .launch
	}

	private func play() {
		listenForSkip()
		Motion.perform(clock) {
			progress = 1
		} completion: {
			splash.animationFinished()
		}
	}

	private func handOff() {
		Motion.perform(.morph) {
			handoff = 1
		} completion: {
			splash.handoffFinished()
		}
	}

	/// Any click or key skips. Command-key shortcuts still reach the app.
	private func listenForSkip() {
		events = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
			MainActor.assumeIsolated { splash.skip() }
			return event.modifierFlags.contains(.command) ? event : nil
		}
	}

	private func stopListening() {
		if let events { NSEvent.removeMonitor(events) }
		events = nil
	}

	/// The cap height that makes the lockup span `widthShare` of the window,
	/// kept within half its height.
	static func capHeight(fitting size: CGSize) -> CGFloat {
		let byWidth = size.width * widthShare / VeritasLockup.width(capHeight: 1)
		let byHeight = size.height * 0.5 / VeritasLockup.height(capHeight: 1)
		return max(min(byWidth, byHeight), 1)
	}

	/// The scale that lands the lockup on the empty state's, or a slight
	/// growth as it fades into an open budget.
	static func endScale(capHeight: CGFloat, target: CGRect?) -> CGFloat {
		guard let target, target.width > 0 else { return 1.12 }
		return target.width / VeritasLockup.width(capHeight: capHeight)
	}

	static func endOffset(from frame: CGRect, to target: CGRect?) -> CGSize {
		guard let target else { return .zero }
		return CGSize(width: target.midX - frame.midX, height: target.midY - frame.midY)
	}
}

private extension CGSize {
	static func * (size: CGSize, factor: Double) -> CGSize {
		CGSize(width: size.width * factor, height: size.height * factor)
	}
}
