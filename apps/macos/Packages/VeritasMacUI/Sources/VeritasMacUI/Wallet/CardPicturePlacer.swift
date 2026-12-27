import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A picture being fitted to a card.
struct CardPicturePlacing: Identifiable {
	let id = UUID()
	let image: CGImage
	var crop: CardPictureCrop

	/// The card's width on the stage.
	static let width: CGFloat = 380

	init(_ image: CGImage) {
		self.image = image
		crop = CardPictureCrop(picture: CGSize(width: image.width, height: image.height), strip: Size.cardStrip / Self.width)
	}
}

/// Place your picture (design/components.md, Use a picture): the picture behind the real strip,
/// dimmed where the card won't show it.
struct CardPicturePlacer: View {
	let kind: CardKind
	let words: CardStrip
	let use: (Data) -> Void
	@State private var placing: CardPicturePlacing
	@State private var dragged = CGSize.zero
	@State private var pinchedFrom: CGFloat?
	@State private var isSaving = false
	@State private var problem: String?
	@FocusState private var hasKeyFocus: Bool
	@Environment(\.dismissTakeover) private var dismiss

	private static let stageHeight: CGFloat = 300

	init(placing: CardPicturePlacing, kind: CardKind, words: CardStrip, use: @escaping (Data) -> Void) {
		self.kind = kind
		self.words = words
		self.use = use
		_placing = State(initialValue: placing)
	}

	var body: some View {
		TakeoverDialog(WalletFormWords.placeTitle) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				stage
				HStack(spacing: Spacing.s3) {
					Slider(value: Binding(get: { placing.crop.zoom }, set: { placing.crop.zoom(to: $0) }), in: CardPictureCrop.zooms) { Text(WalletFormWords.zoom) }
						.tint(Color.accentFill)
						.accessibilityValue(Double(placing.crop.zoom).formatted(.percent.precision(.fractionLength(0))))
						.accessibilityIdentifier("cardPicture.zoom")
					Button(WalletFormWords.center) { center() }
						.buttonStyle(.secondary)
						.controlSize(.small)
						.accessibilityIdentifier("cardPicture.center")
				}
				if let problem { ProblemNote(text: problem) }
				PictureNote(kind: kind)
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("cardPicture.cancel")
			Button(WalletFormWords.usePictureButton) { save() }
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.disabled(isSaving)
				.accessibilityIdentifier("cardPicture.use")
		}
		.tracksUnsavedEdits([placing.crop.zoom, placing.crop.offset.width, placing.crop.offset.height])
		.onAppear { Task { @MainActor in hasKeyFocus = true } }
		.containerIdentifier("sheet.cardPicture")
	}

	private var stage: some View {
		let width = CardPicturePlacing.width
		let size = placing.crop.size
		let picture = CGSize(width: size.width * width, height: size.height * width)
		let offset = CGSize(width: placing.crop.offset.width * width, height: placing.crop.offset.height * width)
		return Color.surfaceWindow
			.overlay {
				Image(decorative: placing.image, scale: 1)
					.resizable()
					.interpolation(.high)
					.frame(width: picture.width, height: picture.height)
					.offset(offset)
			}
			.overlay {
				Hole(width: width).fill(Color.surfaceScrim, style: FillStyle(eoFill: true))
					.mask { Rectangle().frame(width: picture.width, height: picture.height).offset(offset) }
			}
			.overlay { CardFrame(words).frame(width: width) }
			.frame(height: Self.stageHeight)
			.clipShape(.rect(cornerRadius: Radius.control))
			.contentShape(.rect)
			.focusable(interactions: .edit)
			.focused($hasKeyFocus)
			.gesture(drag)
			.simultaneousGesture(pinch)
			.simultaneousGesture(TapGesture(count: 2).onEnded { center() })
			.onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], action: nudge)
			.onKeyPress(characters: CharacterSet(charactersIn: "+=-")) { press in
				placing.crop.zoom(to: placing.crop.zoom + (press.characters == "-" ? -Self.zoomStep : Self.zoomStep))
				return .handled
			}
			.accessibilityElement()
			.accessibilityLabel(WalletFormWords.stageSpoken)
			.accessibilityAdjustableAction { direction in
				placing.crop.zoom(to: placing.crop.zoom + (direction == .decrement ? -Self.zoomStep : Self.zoomStep))
			}
			.accessibilityIdentifier("cardPicture.stage")
	}

	private static let zoomStep: CGFloat = 0.1

	/// Everything but the card.
	private struct Hole: Shape {
		let width: CGFloat

		func path(in rect: CGRect) -> Path {
			let card = CGSize(width: width, height: width / CardFace.shape)
			var path = Path(rect)
			path.addPath(CardOutline().path(in: CGRect(x: rect.midX - card.width / 2, y: rect.midY - card.height / 2, width: card.width, height: card.height)))
			return path
		}
	}

	private var drag: some Gesture {
		DragGesture(minimumDistance: 1)
			.onChanged { value in
				move(value.translation.width - dragged.width, value.translation.height - dragged.height)
				dragged = value.translation
			}
			.onEnded { _ in dragged = .zero }
	}

	private var pinch: some Gesture {
		MagnifyGesture()
			.onChanged { value in
				let start = pinchedFrom ?? placing.crop.zoom
				pinchedFrom = start
				placing.crop.zoom(to: start * value.magnification)
			}
			.onEnded { _ in pinchedFrom = nil }
	}

	private func nudge(_ press: KeyPress) -> KeyPress.Result {
		let step: CGFloat = press.modifiers.contains(.shift) ? 10 : 1
		switch press.key {
		case .leftArrow: move(-step, 0)
		case .rightArrow: move(step, 0)
		case .upArrow: move(0, -step)
		default: move(0, step)
		}
		return .handled
	}

	private func move(_ x: CGFloat, _ y: CGFloat) {
		placing.crop.move(by: CGSize(width: x / CardPicturePlacing.width, height: y / CardPicturePlacing.width))
	}

	private func center() {
		Motion.perform(.settle) { placing.crop.center() }
	}

	private func save() {
		isSaving = true
		let (image, crop) = (placing.image, placing.crop)
		Task {
			let saved = await Task.detached(priority: .userInitiated) { try? CardPictureFile.jpeg(of: image, crop: crop) }.value
			isSaving = false
			guard let saved else {
				problem = WalletFormWords.pictureNotRead
				return
			}
			use(saved)
			dismiss()
		}
	}
}
