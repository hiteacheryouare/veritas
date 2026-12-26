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
		/// On the empty state's brand surface; the gradient fades into it.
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
	/// The landing the move aims at, fixed as it starts so it never changes targets mid-move.
	@State private var target: Landing?

	/// The lockup spans about this much of the window's width.
	static let widthShare = 0.7

	var body: some View {
		GeometryReader { proxy in
			SplashFrame(
				style: splash.style,
				progress: progress,
				handoff: handoff,
				capHeight: Self.capHeight(fitting: proxy.size),
				frame: proxy.frame(in: .global),
				landing: target
			)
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

	/// The window's content has only just been built, and building it holds up
	/// the main thread, so the logo stays still until the lockup it lands on has
	/// stopped moving and frames arrive on time again. The splash goes only once
	/// the spring has settled on the landing, so the still lockup takes over
	/// without a jump.
	private func handOff() {
		Task { @MainActor in
			var calm = HandoffCalm()
			repeat {
				let slept = ContinuousClock.now
				try? await Task.sleep(for: .milliseconds(17))
				calm.frame(took: ContinuousClock.now - slept, landing: measuredLanding)
			} while !calm.isReady && splash.stage == .handingOff
			guard splash.stage == .handingOff else { return }
			target = measuredLanding
			splash.handoffStarted(toward: measuredLanding?.frame)
			Motion.perform(.morph, completionCriteria: .removed) {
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

	/// The logo at one point of the handoff.
	struct Pose: Equatable {
		var scale: CGFloat
		var offset: CGSize
		/// The opacity of the white lockup, the accent lockup and the small-coin art.
		var white: Double
		var accent: Double
		var smallCoin: Double
		var backdrop: Double
		var opacity: Double
	}

	static func pose(handoff: Double, style: LaunchSplash.Style, capHeight: CGFloat, frame: CGRect, landing: Landing?) -> Pose {
		let moves = style != .fade
		let lands = moves && landing != nil
		let recolors = if case .sidebar = landing, moves { handoff } else { 0.0 }
		let scale = moves ? 1 + (endScale(capHeight: capHeight, target: landing?.frame) - 1) * handoff : 1
		let swapsCoin = lands && landsBelowFullCoin(landingCapHeight(landing?.frame))
		let smallCoin = swapsCoin ? smallCoinShare(coinDiameter: VeritasLockup.height(capHeight: capHeight) * scale) : 0
		return Pose(
			scale: scale,
			offset: moves ? endOffset(from: frame, to: landing?.frame) * handoff : .zero,
			white: (1 - recolors) * (1 - smallCoin),
			accent: recolors * (1 - smallCoin),
			smallCoin: smallCoin,
			backdrop: 1 - handoff,
			opacity: lands ? 1 : 1 - handoff
		)
	}
}

/// The splash at one point of its handoff. It's animatable, so every part of
/// the pose comes from the handoff's value on screen in that frame, and the
/// recolor and the coin swap keep step with the move.
private struct SplashFrame: View, Animatable {
	let style: LaunchSplash.Style
	let progress: Double
	var handoff: Double
	let capHeight: CGFloat
	let frame: CGRect
	let landing: LaunchSplashView.Landing?

	nonisolated var animatableData: Double {
		get { handoff }
		set { handoff = newValue }
	}

	var body: some View {
		let pose = LaunchSplashView.pose(handoff: handoff, style: style, capHeight: capHeight, frame: frame, landing: landing)
		let toSidebar = if case .sidebar = landing, style != .fade { true } else { false }
		let landingCap = LaunchSplashView.landingCapHeight(landing?.frame)
		ZStack {
			LaunchBackdrop()
				.opacity(pose.backdrop)
			ZStack {
				lockup
					.foregroundStyle(.textOnBrand)
					.opacity(pose.white)
				if toSidebar {
					lockup
						.foregroundStyle(Color.accent)
						.opacity(pose.accent)
						.transition(.identity)
				}
				if toSidebar, LaunchSplashView.landsBelowFullCoin(landingCap), let landingCap {
					// The lockup at the landing's own size draws the small coin; scaled back up it
					// matches the big one, and takes over before the full coin falls under 33 px.
					VeritasLockup(capHeight: landingCap)
						.foregroundStyle(Color.accent)
						.scaleEffect(1 / LaunchSplashView.endScale(capHeight: capHeight, target: landing?.frame))
						.opacity(pose.smallCoin)
						.transition(.identity)
				}
			}
			.scaleEffect(pose.scale)
			.offset(pose.offset)
			.opacity(pose.opacity)
		}
	}

	/// With Reduce Motion the still lockup only fades.
	@ViewBuilder
	private var lockup: some View {
		switch style {
		case .drawOn: LaunchLockup(style: .drawOn, progress: progress, capHeight: capHeight)
		case .appear: LaunchLockup(style: .appear, progress: progress, capHeight: capHeight)
		case .fade: VeritasLockup(capHeight: capHeight).opacity(progress)
		}
	}
}

/// Tells when the logo can start its move.
struct HandoffCalm {
	/// Frames in a row that came on time with the landing in one place.
	private var calm = 0
	private var frames = 0
	private var landing: LaunchSplashView.Landing?

	static let lateFrame = Duration.milliseconds(50)
	static let settledFrames = 3
	/// How long a calm window gets to say where its lockup is. A collapsed sidebar never does.
	static let unmeasuredFrames = 12
	static let limit = 60

	mutating func frame(took duration: Duration, landing measured: LaunchSplashView.Landing?) {
		frames += 1
		calm = duration < Self.lateFrame && measured == landing ? calm + 1 : 0
		landing = measured
	}

	var isReady: Bool {
		frames >= Self.limit || calm >= (landing == nil ? Self.unmeasuredFrames : Self.settledFrames)
	}
}

/// The launch logo's ground: the person's accent, falling to half its lightness.
/// The light fill in both appearances, so the default is the brand's own primary.
struct LaunchBackdrop: View {
	var body: some View {
		LinearGradient(
			colors: [.accentFill, .accentFill.mix(with: .black, by: 0.5, in: .device)],
			startPoint: .top, endPoint: .bottom
		)
		.environment(\.colorScheme, .light)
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
