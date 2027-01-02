import AppKit
import SwiftUI

/// Autumn in the sidebar header: leaves that fall without stopping and a few that have settled.
/// Where a leaf is depends only on the time, so a picture and the running window agree.
public enum LeafFall {
	public struct Pose: Equatable, Sendable {
		public let point: CGPoint
		public let turn: Double
		/// How much of its face shows as it tumbles, −1 to 1.
		public let face: Double
		public let opacity: Double
	}

	public static let count = 7
	public static let settledCount = 9
	static let size: CGFloat = 11

	/// Seconds from a leaf letting go to the same leaf letting go again.
	static func period(_ leaf: Int) -> Double {
		11 + 6 * scatter(leaf, 3)
	}

	/// The share of a leaf's period it spends on the ground before it fades.
	private static let rest = 0.22

	static func scale(_ leaf: Int) -> CGFloat { 0.78 + 0.38 * scatter(leaf, 9) }

	static func falling(_ leaf: Int, at share: Double, in area: CGSize) -> Pose {
		let home = (Double(leaf) + 0.15 + 0.7 * scatter(leaf, 1)) / Double(count) * area.width
		let fall = min(share / (1 - rest), 1)
		let ground = area.height - size * 0.5
		let swings = 1.5 + 1.5 * scatter(leaf, 2)
		let phase = scatter(leaf, 4) * 2 * .pi
		let calm = 1 - pow(fall, 5)
		let sway = (7 + 7 * scatter(leaf, 5)) * sin(fall * swings * 2 * .pi + phase) * calm
		let dip = 2.2 * cos(2 * (fall * swings * 2 * .pi + phase)) * calm * min(fall * 8, 1)
		let lean = 0.75 * cos(fall * swings * 2 * .pi + phase) * calm
		let spin = (scatter(leaf, 6) - 0.5) * 5 * fall
		let gone = max((share - 0.95) / 0.05, 0)
		return Pose(
			point: CGPoint(x: home + sway, y: -size + fall * (ground + size) + dip),
			turn: lean + spin,
			face: 1 - calm * (0.5 - 0.5 * cos(fall * swings * 2.3 * .pi + phase)) * 0.7,
			opacity: min(share / 0.06, 1) * (1 - gone)
		)
	}

	/// Leaves on the ground, gathered toward the right, away from the budget's name.
	static func settled(_ leaf: Int, in area: CGSize) -> Pose {
		let places = [0.07, 0.3, 0.34, 0.56, 0.69, 0.72, 0.84, 0.9, 0.945]
		return Pose(
			point: CGPoint(x: area.width * places[leaf], y: area.height - size * (0.42 + 0.24 * scatter(leaf, 12))),
			turn: (leaf.isMultiple(of: 2) ? 1 : -1) * (1.1 + 1.1 * scatter(leaf, 13)),
			face: 0.62 + 0.38 * scatter(leaf, 14),
			opacity: 1
		)
	}

	static func color(_ leaf: Int) -> ColorToken {
		ColorToken.seasonalLeaves[leaf % ColorToken.seasonalLeaves.count]
	}

	static let outline = Path(svg: "M0 -8C3 -7 6.5 -3.5 6.2 0.5C6 4 3.5 6.2 0.6 7L0.9 10.5H-0.9L-0.6 7C-3.5 6.2 -6 4 -6.2 0.5C-6.5 -3.5 -3 -7 0 -8Z")

	static let vein = Path { path in
		path.move(to: CGPoint(x: 0, y: -5))
		path.addLine(to: CGPoint(x: 0, y: 7))
		for (y, reach) in [(-1.5, 2.8), (2.0, 3.2)] {
			path.move(to: CGPoint(x: 0, y: y + 2.2))
			path.addLine(to: CGPoint(x: -reach, y: y))
			path.move(to: CGPoint(x: 0, y: y + 2.2))
			path.addLine(to: CGPoint(x: reach, y: y))
		}
	}

	/// A repeatable spread of numbers in 0..<1, so every window drops the same leaves.
	private static func scatter(_ index: Int, _ salt: UInt64) -> Double {
		var noise = SplitMix64(seed: UInt64(index) &* 977 &+ salt &* 131)
		return noise.next()
	}
}

/// The leaves, drawn as layers that Core Animation moves, so the app itself does nothing per frame.
public struct FallingLeaves: NSViewRepresentable {
	private let isRunning: Bool
	private let isStill: Bool
	private let clearOf: [CGRect]

	/// With `isStill` only the settled leaves show. Leaves thin out behind `clearOf`.
	public init(isRunning: Bool, isStill: Bool, clearOf: [CGRect] = []) {
		self.isRunning = isRunning
		self.isStill = isStill
		self.clearOf = clearOf
	}

	public func makeNSView(context: Context) -> LeafView { LeafView() }

	public func updateNSView(_ view: LeafView, context: Context) {
		view.clearOf = clearOf
		view.show(isRunning: isRunning, isStill: isStill, moment: context.environment.leavesAt)
	}
}

extension EnvironmentValues {
	/// Holds the leaves at one time of their fall, for a picture.
	@Entry public var leavesAt: Double? = nil
}

public final class LeafView: NSView {
	private let ground = CALayer()
	private let air = CALayer()
	private var falling: [CALayer] = []
	private var settled: [CALayer] = []
	private var laidOut = CGSize.zero
	private var isRunning = false
	private var isStill = false
	private var moment: Double?
	private weak var watched: NSWindow?
	var clearOf: [CGRect] = [] {
		didSet { if clearOf != oldValue { maskText() } }
	}

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		layer?.masksToBounds = true
		layer?.addSublayer(ground)
		layer?.addSublayer(air)
		settled = (0..<LeafFall.settledCount).map { Self.leaf($0 + 2, scale: 1) }
		falling = (0..<LeafFall.count).map { Self.leaf($0, scale: LeafFall.scale($0)) }
		settled.forEach(ground.addSublayer)
		falling.forEach(air.addSublayer)
		setAccessibilityHidden(true)
	}

	required init?(coder: NSCoder) { nil }

	public override var isFlipped: Bool { true }

	public override func hitTest(_ point: NSPoint) -> NSView? { nil }

	public override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if let watched { NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: watched) }
		watched = window
		if let window {
			NotificationCenter.default.addObserver(self, selector: #selector(coveredOrShown), name: NSWindow.didChangeOcclusionStateNotification, object: window)
		}
		needsLayout = true
	}

	public override func viewDidHide() {
		super.viewDidHide()
		needsLayout = true
	}

	public override func viewDidUnhide() {
		super.viewDidUnhide()
		needsLayout = true
	}

	@objc private func coveredOrShown() { needsLayout = true }

	lazy var isSeen: () -> Bool = { [weak self] in
		guard let self else { return false }
		return !isHiddenOrHasHiddenAncestor && window?.occlusionState.contains(.visible) == true
	}

	/// Whether leaves are moving right now.
	public var isFalling: Bool { air.speed > 0 && falling.first?.animation(forKey: "fall") != nil }

	func show(isRunning: Bool, isStill: Bool, moment: Double?) {
		self.isRunning = isRunning
		self.isStill = isStill
		self.moment = moment
		needsLayout = true
	}

	public override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if bounds.size != laidOut {
			laidOut = bounds.size
			ground.frame = bounds
			air.frame = bounds
			for (index, leaf) in settled.enumerated() { Self.place(leaf, LeafFall.settled(index, in: bounds.size)) }
			for leaf in falling { leaf.removeAnimation(forKey: "fall") }
			maskText()
		}
		air.isHidden = isStill
		if let moment {
			for (index, leaf) in falling.enumerated() {
				let share = (moment / LeafFall.period(index) + Self.start(index)).truncatingRemainder(dividingBy: 1)
				Self.place(leaf, LeafFall.falling(index, at: share, in: bounds.size))
			}
		} else if !isStill, bounds.width > 0 {
			if falling.first?.animation(forKey: "fall") == nil { drop() }
			pause(!isRunning || !isSeen())
		}
		CATransaction.commit()
	}

	/// Leaves are spread over their fall from the start, so the header never begins empty.
	private static func start(_ leaf: Int) -> Double {
		(Double(leaf) * 0.618_034).truncatingRemainder(dividingBy: 1)
	}

	private func drop() {
		for (index, leaf) in falling.enumerated() {
			let poses = (0...90).map { LeafFall.falling(index, at: Double($0) / 90, in: bounds.size) }
			Self.place(leaf, poses[0])
			let place = CAKeyframeAnimation(keyPath: "position")
			place.values = poses.map { NSValue(point: $0.point) }
			let turn = CAKeyframeAnimation(keyPath: "transform")
			turn.values = poses.map { NSValue(caTransform3D: Self.transform($0)) }
			let fade = CAKeyframeAnimation(keyPath: "opacity")
			fade.values = poses.map(\.opacity)
			let fall = CAAnimationGroup()
			fall.animations = [place, turn, fade]
			fall.duration = LeafFall.period(index) * Motion.timeScale
			fall.timeOffset = fall.duration * Self.start(index)
			fall.repeatCount = .infinity
			fall.isRemovedOnCompletion = false
			fall.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
			leaf.add(fall, forKey: "fall")
		}
	}

	private func pause(_ paused: Bool) {
		guard paused == (air.speed > 0) else { return }
		if paused {
			let now = air.convertTime(CACurrentMediaTime(), from: nil)
			air.speed = 0
			air.timeOffset = now
		} else {
			let held = air.timeOffset
			air.speed = 1
			air.timeOffset = 0
			air.beginTime = 0
			air.beginTime = air.convertTime(CACurrentMediaTime(), from: nil) - held
		}
	}

	private func maskText() {
		guard !clearOf.isEmpty else {
			layer?.mask = nil
			return
		}
		let mask = CALayer()
		mask.frame = bounds
		let open = CAShapeLayer()
		let outline = CGMutablePath()
		outline.addRect(bounds)
		for frame in clearOf { outline.addRect(frame.insetBy(dx: -2, dy: -1)) }
		open.path = outline
		open.fillRule = .evenOdd
		let dim = CALayer()
		dim.frame = bounds
		dim.backgroundColor = CGColor(gray: 0, alpha: 0.14)
		mask.addSublayer(open)
		mask.addSublayer(dim)
		layer?.mask = mask
	}

	private static func transform(_ pose: LeafFall.Pose) -> CATransform3D {
		CATransform3DScale(CATransform3DMakeRotation(pose.turn, 0, 0, 1), pose.face, 1, 1)
	}

	private static func place(_ leaf: CALayer, _ pose: LeafFall.Pose) {
		leaf.position = pose.point
		leaf.transform = transform(pose)
		leaf.opacity = Float(pose.opacity)
	}

	private static func leaf(_ index: Int, scale: CGFloat) -> CALayer {
		let unit = LeafFall.size / 18 * scale
		let fit = CGAffineTransform(scaleX: unit, y: unit)
		let blade = CAShapeLayer()
		blade.path = LeafFall.outline.applying(fit).cgPath
		blade.fillColor = NSColor(Color(LeafFall.color(index))).cgColor
		let vein = CAShapeLayer()
		vein.path = LeafFall.vein.applying(fit).cgPath
		vein.strokeColor = CGColor(gray: 1, alpha: 0.38)
		vein.fillColor = nil
		vein.lineWidth = 0.5
		vein.lineCap = .round
		blade.addSublayer(vein)
		return blade
	}
}
