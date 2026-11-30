import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// The launch logo over the whole window (design/motion.md, launch). It plays
/// its clock, holds while the budget is still opening, then shrinks onto the
/// lockup the window shows next: the empty state's, or the sidebar's as the
/// open budget fades in around it. A click or key press skips it.
struct LaunchSplashView: View {
	/// The lockup the logo lands on, in global coordinates.
	enum Landing: Equatable {
		/// On the brand gradient, so the backdrop stays.
		case emptyState(CGRect)
		/// In the sidebar, in the accent color, as the budget fades in.
		case sidebar(CGRect)

		var frame: CGRect {
			switch self {
			case .emptyState(let frame), .sidebar(let frame): frame
			}
		}
	}

	let splash: LaunchSplash
	/// `nil` when there's nothing measured to land on, such as a collapsed
	/// sidebar: the logo then grows slightly as it fades.
	let landing: Landing?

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
			let lands = moves && landing != nil
			let recolors = if case .sidebar = landing, moves { handoff } else { 0.0 }
			ZStack {
				LinearGradient(colors: [.brand, .brandDeep], startPoint: .top, endPoint: .bottom)
					.environment(\.colorScheme, .dark)
					.opacity(Self.keepsBackdrop(landing, moves: moves) ? 1 : 1 - handoff)
				ZStack {
					lockup(capHeight: capHeight)
						.foregroundStyle(.textOnBrand)
						.opacity(1 - recolors)
					if recolors > 0 {
						lockup(capHeight: capHeight)
							.foregroundStyle(Color.accent)
							.opacity(recolors)
					}
				}
				.scaleEffect(moves ? 1 + (Self.endScale(capHeight: capHeight, target: landing?.frame) - 1) * handoff : 1)
				.offset(moves ? Self.endOffset(from: frame, to: landing?.frame) * handoff : .zero)
				.opacity(lands ? 1 : 1 - handoff)
			}
		}
		.ignoresSafeArea()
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

	/// The empty state sits on the same gradient, so landing there keeps it;
	/// everything else fades it out around the logo.
	static func keepsBackdrop(_ landing: Landing?, moves: Bool) -> Bool {
		if case .emptyState = landing, moves { true } else { false }
	}

	/// The scale that lands the lockup on its target's size, or a slight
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
