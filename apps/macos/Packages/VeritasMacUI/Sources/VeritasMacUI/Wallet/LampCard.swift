import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A card's face where the lamp works (design/layouts.md §22, Holding the lamp): a click changes the
/// design, and holding it down shows the design's other form.
struct LampCard: View {
	let art: CardArt
	var strip = CardFace.Strip.art
	var isPutAway = false
	/// What's on the strip, for VoiceOver.
	var spoken: String?
	let lamp: CardLamp
	/// `nil` when the budget can't be changed.
	let changeDesign: (() -> Void)?
	@State private var size = CGSize.zero
	@FocusState private var isFocused: Bool
	@GestureState private var isPressed = false
	@Environment(\.isEnabled) private var isEnabled

	private static var ring: CGFloat { 2 }

	var body: some View {
		CardFace(art, strip: strip, isPutAway: isPutAway, isRaised: lamp.isRaised, lamp: lamp)
			.offset(y: lamp.isRaised ? -2 : 0)
			.motion(.settle, value: lamp.isRaised)
			.overlay {
				if isFocused {
					CardOutline()
						.inset(by: -(Self.ring * 1.5))
						.stroke(Color.focusRing, lineWidth: Self.ring)
				}
			}
			.motion(.fast, value: isFocused)
			.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
			.contentShape(CardOutline())
			.gesture(press)
			.focusable(interactions: .activate)
			.focusEffectDisabled()
			.focused($isFocused)
			.pageKeyPress(keys: [.space], phases: .all) { key in
				switch key.phase {
				case .down: lamp.press(at: nil)
				case .up: if lamp.release() { changeDesign?() }
				default: break
				}
				return .handled
			}
			.pageKeyPress(.return) {
				guard let changeDesign else { return .ignored }
				changeDesign()
				return .handled
			}
			.onChange(of: isFocused) { _, focused in
				if !focused { lamp.release() }
			}
			.onChange(of: isEnabled) { _, enabled in
				// A dialog over the card keeps Space's key-up from it.
				if !enabled { lamp.release() }
			}
			.onChange(of: isPressed) { _, pressed in
				// The system took the press away.
				if !pressed { lamp.release() }
			}
			.onDisappear {
				lamp.release()
				lamp.turnOff()
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(art.name)
			.accessibilityValue(spoken ?? "")
			.accessibilityAddTraits(.isButton)
			.accessibilityAction { changeDesign?() }
			.accessibilityActions {
				if art.hasOtherForm { LampButton(lamp: lamp, art: art) }
			}
			.accessibilityIdentifier("card.art")
	}

	private var press: some Gesture {
		DragGesture(minimumDistance: 0)
			.updating($isPressed) { _, pressed, _ in pressed = true }
			.onChanged { lamp.press(at: UnitPoint(x: $0.location.x / max(size.width, 1), y: $0.location.y / max(size.height, 1))) }
			.onEnded { value in
				if lamp.release(), CGRect(origin: .zero, size: size).contains(value.location) { changeDesign?() }
			}
	}
}

/// Turns the lamp on and leaves it on, for anyone who can't hold a key or a button.
struct LampButton: View {
	let lamp: CardLamp
	let art: CardArt
	@Environment(\.colorScheme) private var scheme

	var body: some View {
		Button(lamp.isOn ? WalletWords.turnOffLamp : WalletWords.turnOnLamp) {
			lamp.toggle()
			AccessibilityNotification.Announcement(lamp.isOn ? shows : WalletWords.lampIsOff).post()
		}
		.accessibilityIdentifier("card.lamp")
	}

	/// The night form in light mode, and the day form in dark.
	private var shows: String {
		guard case .design(let id, _) = art else { return "" }
		let words = CardArt.design(id).words
		return scheme == .dark ? words.day : words.night
	}
}

extension CardArt {
	/// A picture someone added has only the one.
	var hasOtherForm: Bool {
		if case .design = self { true } else { false }
	}

	var name: String {
		if case .design(let id, _) = self { CardArt.design(id).name } else { WalletFormWords.yourPicture }
	}
}
