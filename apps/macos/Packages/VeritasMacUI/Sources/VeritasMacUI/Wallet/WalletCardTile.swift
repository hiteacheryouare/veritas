import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// One card on the Wallet's page. It rises under the pointer and shows its ⋯. The focus ring sits
/// on the page and never on the art, so it reads with any design.
struct WalletCardTile<MenuContent: View>: View {
	let card: WalletCard
	let words: WalletCardWords
	let art: CardArt
	let isSelected: Bool
	let isDragged: Bool
	let open: () -> Void
	let drag: (CGSize, _ ended: Bool) -> Void
	@ViewBuilder let menu: MenuContent
	@State private var isHovering = false
	@State private var isDragging = false
	@GestureState private var isPressed = false

	/// Under this a press is still a click.
	private static var dragStart: CGFloat { 6 }

	private var isRaised: Bool { isDragged || (isHovering && !isPressed) }

	var body: some View {
		CardFace(art, strip: .shown(words.strip), isPutAway: card.putAway != nil, isRaised: isRaised)
			.overlay(alignment: .topTrailing) {
				if isHovering, !isDragged {
					moreButton.motionTransition(.fade)
				}
			}
			.overlay {
				if isSelected {
					CardOutline()
						.inset(by: -Spacing.s1)
						.stroke(Color.focusRing, lineWidth: 2)
				}
			}
			.offset(y: isRaised ? -2 : 0)
			.motion(.settle, value: isRaised)
			.motion(.press, value: isPressed)
			.motion(.fast, value: isSelected)
			.contentShape(CardOutline())
			.gesture(press)
			.onChange(of: isPressed) { _, pressed in
				// The system took the drag away, so it ends where it began.
				guard !pressed, isDragging else { return }
				isDragging = false
				drag(.zero, true)
			}
			.trackingHover { isHovering = $0 }
			.contextMenu { menu }
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(words.spoken)
			.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
			.accessibilityAction { open() }
			.accessibilityActions { menu }
			.accessibilityIdentifier("wallet.card.\(card.id)")
	}

	private var press: some Gesture {
		DragGesture(minimumDistance: 0, coordinateSpace: .global)
			.updating($isPressed) { _, pressed, _ in pressed = true }
			.onChanged { value in
				if !isDragging, hypot(value.translation.width, value.translation.height) >= Self.dragStart, card.putAway == nil { isDragging = true }
				if isDragging { drag(value.translation, false) }
			}
			.onEnded { value in
				if isDragging {
					isDragging = false
					drag(value.translation, true)
				} else if hypot(value.translation.width, value.translation.height) < Self.dragStart {
					open()
				}
			}
	}

	private var moreButton: some View {
		Menu {
			menu
		} label: {
			Label(WalletWords.more, systemImage: "ellipsis")
				.labelStyle(.iconOnly)
				.foregroundStyle(.textPrimary)
				.frame(width: Size.control, height: Size.controlSmall)
				.background(.surfaceRaised, in: .rect(cornerRadius: Radius.field))
				.overlay { RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.edgeControl) }
				.contentShape(.rect)
		}
		.menuStyle(.button)
		.buttonStyle(.plain)
		.menuIndicator(.hidden)
		.fixedSize()
		.padding(Spacing.s2)
		.help(WalletWords.more)
		.accessibilityHidden(true)
	}
}

extension WalletCardWords {
	var strip: CardStrip {
		CardStrip(name: name, caption: caption, captionWarns: captionWarns, figure: figure, figureWord: figureWord)
	}
}
