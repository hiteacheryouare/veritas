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
	let hasKeyFocus: Bool
	let menuRequests: Int
	let isDragged: Bool
	/// Passes over the card once when the person spends the last of it (GC-7.1).
	let lamp: CardLamp?
	let open: () -> Void
	let drag: (CGSize, _ ended: Bool) -> Void
	@ViewBuilder let menu: MenuContent
	@State private var isHovering = false
	@State private var isDragging = false
	@GestureState private var isPressed = false

	/// The ring's width, and its gap from the card.
	private static var ring: CGFloat { 2 }

	/// Under this a press is still a click.
	private static var dragStart: CGFloat { 6 }

	private var isRaised: Bool { isDragged || lamp?.isRaised == true || (isHovering && !isPressed) }

	var body: some View {
		CardFace(art, strip: .shown(words.strip), isPutAway: card.putAway != nil, isRaised: isRaised, lamp: lamp)
			.overlay(alignment: .topTrailing) {
				if isHovering, !isDragged {
					moreButton.motionTransition(.instant)
				}
			}
			.overlay {
				if isSelected, hasKeyFocus {
					CardOutline()
						.inset(by: -(Self.ring * 1.5))
						.stroke(Color.focusRing, lineWidth: Self.ring)
				}
			}
			.offset(y: isRaised ? -2 : 0)
			.motion(.settle, value: isRaised)
			.motion(.press, value: isPressed)
			.motion(.fast, value: isSelected && hasKeyFocus)
			.background { if isSelected { KeyboardMenu(requests: menuRequests) { menu } } }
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

/// Opens a menu at its view when someone asks for it from the keyboard, which SwiftUI's own menus can't do.
private struct KeyboardMenu<MenuContent: View>: NSViewRepresentable {
	let requests: Int
	@ViewBuilder let menu: MenuContent

	final class Coordinator {
		var answered: Int

		init(answered: Int) {
			self.answered = answered
		}
	}

	func makeCoordinator() -> Coordinator { Coordinator(answered: requests) }

	func makeNSView(context: Context) -> NSView { NSView() }

	func updateNSView(_ view: NSView, context: Context) {
		guard requests != context.coordinator.answered else { return }
		context.coordinator.answered = requests
		let menu = NSHostingMenu(rootView: menu)
		// A menu tracks until it closes, so it can't open inside a view update.
		Task { @MainActor in
			guard view.window != nil else { return }
			menu.popUp(positioning: nil, at: NSPoint(x: Spacing.s4, y: view.isFlipped ? view.bounds.maxY : view.bounds.minY), in: view)
		}
	}
}

extension WalletCardWords {
	var strip: CardStrip { strip(isExampleName: false) }

	func strip(isExampleName: Bool) -> CardStrip {
		CardStrip(name: name, isExampleName: isExampleName, caption: caption, captionWarns: captionWarns, figure: figure, figureWord: figureWord, displacedDate: displacedDate)
	}
}
