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
	@State private var window = SplashWindow()
	/// The landing as last measured, for the handoff that waits on it.
	@State private var measuredLanding: Landing?

	/// The lockup spans about this much of the window's width.
	static let widthShare = 0.7

	var body: some View {
		GeometryReader { proxy in
			let frame = proxy.frame(in: .global)
			let capHeight = Self.capHeight(fitting: proxy.size)
			let moves = splash.style != .fade
			let lands = moves && landing != nil
			let recolors = if case .sidebar = landing, moves { handoff } else { 0.0 }
			let endScale = Self.endScale(capHeight: capHeight, target: landing?.frame)
			let scale = 1 + (endScale - 1) * handoff
			let landingCap = Self.landingCapHeight(landing?.frame)
			let swapsCoin = lands && Self.landsBelowFullCoin(landingCap)
			let smallArt = swapsCoin ? Self.smallCoinShare(coinDiameter: VeritasLockup.height(capHeight: capHeight) * scale) : 0
			ZStack {
				LinearGradient(colors: [.brand, .brandDeep], startPoint: .top, endPoint: .bottom)
					.environment(\.colorScheme, .dark)
					.opacity(Self.keepsBackdrop(landing, moves: moves) ? 1 : 1 - handoff)
				ZStack {
					lockup(capHeight: capHeight)
						.foregroundStyle(.textOnBrand)
						.opacity((1 - recolors) * (1 - smallArt))
					if recolors > 0 {
						lockup(capHeight: capHeight)
							.foregroundStyle(Color.accent)
							.opacity(recolors * (1 - smallArt))
					}
					if smallArt > 0, let landingCap {
						// The lockup at the landing's own size draws the small coin; scaled back up it
						// matches the big one, and takes over before the full coin falls under 33 px.
						VeritasLockup(capHeight: landingCap)
							.foregroundStyle(Color.accent)
							.scaleEffect(1 / endScale)
							.opacity(smallArt)
					}
				}
				.scaleEffect(moves ? scale : 1)
				.offset(moves ? Self.endOffset(from: frame, to: landing?.frame) * handoff : .zero)
				.opacity(lands ? 1 : 1 - handoff)
			}
		}
		.ignoresSafeArea()
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Veritas")
		.accessibilityIdentifier("launchSplash")
		.background(WindowReader(window: window))
		.onAppear {
			measuredLanding = landing
			play()
		}
		.onDisappear(perform: stopListening)
		.onChange(of: landing) { _, landing in measuredLanding = landing }
		.onChange(of: splash.stage) { _, stage in
			switch stage {
			case .handingOff: handOff()
			case .done: stopListening()
			case .playing, .holding: break
			}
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
			guard let hold = splash.hold else { return splash.animationFinished() }
			Task { @MainActor in
				try? await Task.sleep(for: hold)
				splash.animationFinished()
			}
		}
	}

	/// The open can finish before the sidebar has reported where its lockup is,
	/// so the logo waits a few turns for the measurement rather than aim at
	/// nothing and change targets mid-move.
	private func handOff() {
		Task { @MainActor in
			var turns = 0
			while measuredLanding == nil, turns < 4, splash.stage == .handingOff {
				try? await Task.sleep(for: .milliseconds(30))
				turns += 1
			}
			guard splash.stage == .handingOff else { return }
			Motion.perform(.morph) {
				handoff = 1
			} completion: {
				splash.handoffFinished()
			}
		}
	}

	/// A click or key in the splash's own window skips. Command-key shortcuts,
	/// and everything in other windows, sheets and alerts, reach the app.
	private func listenForSkip() {
		guard events == nil else { return }
		let splash = splash
		let covered = window
		events = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
			guard Self.covers(event.window, splashWindow: covered.window, keyWindow: NSApp.keyWindow) else { return event }
			MainActor.assumeIsolated { splash.skip() }
			return event.modifierFlags.contains(.command) ? event : nil
		}
	}

	/// Whether an event landed in the window the logo covers. An event with no
	/// window, as a synthesized one can be, counts when the splash's window is
	/// the key window. Before the window is known the splash takes every event,
	/// as it did before it was scoped, for the first moments only.
	static func covers(_ eventWindow: NSWindow?, splashWindow: NSWindow?, keyWindow: NSWindow?) -> Bool {
		guard let splashWindow else { return true }
		guard let eventWindow else { return splashWindow === keyWindow }
		return eventWindow === splashWindow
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

	/// The cap height of a lockup that fills the landing.
	static func landingCapHeight(_ target: CGRect?) -> CGFloat? {
		guard let target, target.width > 0 else { return nil }
		return target.width / VeritasLockup.width(capHeight: 1)
	}

	/// design/brand/README.md: the full coin is for 33 px and up.
	static let fullCoinMinimum: CGFloat = 33

	/// Whether the landing is small enough that it shows the small coin.
	static func landsBelowFullCoin(_ landingCap: CGFloat?) -> Bool {
		guard let landingCap else { return false }
		return VeritasLockup.height(capHeight: landingCap) < fullCoinMinimum
	}

	/// 0 while the full coin is comfortably big, 1 once it reaches the minimum:
	/// the share of the small coin in the cross-fade.
	static func smallCoinShare(coinDiameter: CGFloat) -> Double {
		let fadeLength: CGFloat = 15
		return Double(min(max((fullCoinMinimum + fadeLength - coinDiameter) / fadeLength, 0), 1))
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

/// The window the splash sits in, filled in as soon as its view has one.
final class SplashWindow {
	weak var window: NSWindow?
}

private struct WindowReader: NSViewRepresentable {
	let window: SplashWindow

	func makeNSView(context: Context) -> NSView {
		Reader(box: window)
	}

	func updateNSView(_ view: NSView, context: Context) {}

	private final class Reader: NSView {
		let box: SplashWindow

		init(box: SplashWindow) {
			self.box = box
			super.init(frame: .zero)
		}

		required init?(coder: NSCoder) { nil }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			box.window = window
		}
	}
}

private extension CGSize {
	static func * (size: CGSize, factor: Double) -> CGSize {
		CGSize(width: size.width * factor, height: size.height * factor)
	}
}
