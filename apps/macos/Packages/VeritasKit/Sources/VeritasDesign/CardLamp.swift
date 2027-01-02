import AppKit
import SwiftUI

/// The lamp over one card (design/layouts.md §22), which brings up the design's other form: in a
/// soft pool where someone holds the card, or over all of it from a menu.
@MainActor
@Observable
public final class CardLamp {
	/// Released before this, a press is still a click.
	static let hold = 0.3
	/// Shares of the card's width.
	static let pool = 0.32
	/// Past every corner from the middle, soft edge included.
	static let whole = 0.9

	private enum Press {
		case none, waiting, lit, spent
	}

	/// Turned on from a menu, until it's turned off or the card's page goes.
	public private(set) var isOn = false
	private(set) var center = UnitPoint.center
	private(set) var radius = 0.0
	/// Whether the other form is on the card at all.
	private(set) var isDrawn = false

	/// The other form's picture, or `nil` for a card that has none.
	@ObservationIgnored var form: CardArtCache.Key?
	@ObservationIgnored private var press = Press.none
	@ObservationIgnored private var holding: Task<Void, Never>?
	@ObservationIgnored private var keys: Any?

	private let reducesMotion: @MainActor () -> Bool

	public init(reducesMotion: @escaping @MainActor () -> Bool = { Motion.systemReducesMotion }) {
		self.reducesMotion = reducesMotion
	}

	// MARK: Holding it

	/// `point` is where the pointer is, or `nil` for a key, which lights the whole card.
	public func press(at point: UnitPoint?) {
		switch press {
		case .none:
			press = .waiting
			center = Self.inside(point ?? .center)
			guard let form, !isOn else { return }
			isDrawn = true
			let motion = point == nil ? Motion.sheet : .settle
			let radius = point == nil ? Self.whole : Self.pool
			holding = Task {
				async let picture = CardArtCache.shared.picture(form)
				try? await Task.sleep(for: .seconds(Self.hold))
				guard !Task.isCancelled, press == .waiting else { return }
				press = .lit
				watchEscape()
				guard await picture != nil, !Task.isCancelled, press == .lit else { return }
				move(motion) { self.radius = radius }
			}
		case .waiting, .lit:
			if let point { center = Self.inside(point) }
		case .spent: break
		}
	}

	/// Whether the press that ended was a click. It's fine to let go twice, as a drag that ends does.
	@discardableResult
	public func release() -> Bool {
		let ended = press
		press = .none
		if ended == .waiting || ended == .lit { letGo(wasLit: ended == .lit) }
		return ended == .waiting
	}

	private func letGo(wasLit: Bool) {
		holding?.cancel()
		holding = nil
		if let keys { NSEvent.removeMonitor(keys) }
		keys = nil
		guard !isOn else { return }
		if wasLit { putOut() } else { isDrawn = false }
	}

	/// Esc puts it out while the button is still down, and letting go then does nothing.
	private func watchEscape() {
		keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard event.keyCode == 53, let self else { return event }
			press = .spent
			letGo(wasLit: true)
			return nil
		}
	}

	// MARK: Leaving it on

	public func toggle() {
		if isOn { turnOff() } else { turnOn() }
	}

	private func turnOn() {
		guard let form else { return }
		isOn = true
		isDrawn = true
		center = .center
		Task {
			guard await CardArtCache.shared.picture(form) != nil, isOn else { return }
			move(.sheet) { radius = Self.whole }
		}
	}

	/// Also for a page that goes away, and a card whose design changes.
	public func turnOff() {
		isOn = false
		putOut()
	}

	private func putOut() {
		move(.fast) { radius = 0 } completion: { [self] in
			if radius == 0, !isOn, press == .none || press == .spent { isDrawn = false }
		}
	}

	/// With Reduce Motion the whole card fades, so both ways take the one motion that has a fade.
	private func move(_ motion: Motion, _ change: () -> Void, completion: @escaping () -> Void = {}) {
		let reduces = reducesMotion()
		Motion.perform(reduces ? .sheet : motion, reduceMotion: reduces, change, completion: completion)
	}

	private static func inside(_ point: UnitPoint) -> UnitPoint {
		UnitPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
	}
}

/// The card's other form, as much of it as the lamp shows.
struct LampLight: View {
	let art: CardArt
	let lamp: CardLamp
	@State private var width: CGFloat = 0
	@Environment(\.colorScheme) private var scheme
	@Environment(\.displayScale) private var scale
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var form: CardArtCache.Key? {
		guard case .design(let id, let colorway) = art, width > 0 else { return nil }
		return CardArtCache.Key(design: id, colorway: colorway, isDark: scheme != .dark, width: width, scale: scale)
	}

	var body: some View {
		Color.clear
			.overlay {
				if lamp.isDrawn { CardArtView(art: art, showsOtherForm: true).mask { light } }
			}
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
			.onChange(of: form, initial: true) { _, form in lamp.form = form }
			.onChange(of: art) { lamp.turnOff() }
	}

	@ViewBuilder private var light: some View {
		if reduceMotion {
			Rectangle().opacity(lamp.radius > 0 ? 1 : 0)
		} else {
			LampPool(center: lamp.center, radius: lamp.radius)
		}
	}
}

/// A round light whose last third fades out. The center never animates, so it stays under the pointer.
private struct LampPool: View, Animatable {
	let center: UnitPoint
	var radius: Double

	nonisolated var animatableData: Double {
		get { radius }
		set { radius = newValue }
	}

	var body: some View {
		GeometryReader { card in
			let reach = max(radius, 0) * card.size.width
			RadialGradient(colors: [.black, .clear], center: center, startRadius: reach * 2 / 3, endRadius: max(reach, 0.01))
				.opacity(radius > 0 ? 1 : 0)
		}
	}
}
