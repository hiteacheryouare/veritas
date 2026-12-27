import SwiftUI
import UniformTypeIdentifiers
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every design a card can have, or a picture of the person's own (design/components.md, Card design
/// picker). Nothing is kept until it's used.
struct CardDesignPicker: View {
	let kind: CardKind
	let words: CardStrip
	let use: (CardLook) -> Void
	@State private var look: CardLook
	/// The person's picture. It stays a choice while the picker is open, whatever is chosen.
	@State private var picture: Data?
	@State private var query: String
	@State private var pointedAt: String?
	@State private var pointedColor: Int?
	@State private var isChoosingFile = false
	@State private var isDropTargeted = false
	@State private var reading: UUID?
	@State private var problem: String?
	@State private var placing: CardPicturePlacing?
	@FocusState private var focus: Field?
	@Environment(\.dismissTakeover) private var dismiss

	private enum Field: Hashable {
		case tiles, colors
	}

	private static let columns = 4
	private static let previewWidth: CGFloat = 216
	/// A scroll view cuts off the shadow and the rings of what's at its edge.
	private static let ringRoom = Spacing.s2
	private static let ownPicture = "picture"

	init(kind: CardKind, words: CardStrip, look: CardLook, query: String = "", use: @escaping (CardLook) -> Void) {
		self.kind = kind
		self.words = words
		self.use = use
		_look = State(initialValue: look)
		_picture = State(initialValue: look.picture)
		_query = State(initialValue: query)
	}

	private var shelves: [CardShelfOfDesigns] { CardCatalog.shelves(first: kind.designs, matching: query) }
	private var design: CardDesign { CardArt.design(look.design) }
	private var chosen: String { look.picture == nil ? design.id : Self.ownPicture }

	var body: some View {
		TakeoverDialog(WalletFormWords.pickerTitle, scrolls: false) {
			HStack(alignment: .top, spacing: Spacing.s5) {
				ScrollView { preview.padding(Self.ringRoom) }
					.scrollBounceBehavior(.basedOnSize)
					.frame(width: Self.previewWidth + Self.ringRoom * 2)
					.padding(-Self.ringRoom)
				Divider()
				tiles
			}
			.background {
				if isDropTargeted { RoundedRectangle(cornerRadius: Radius.control).fill(Color.accentSoft) }
			}
		} footer: {
			Button("Cancel", role: .cancel) { dismiss() }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("cardDesigns.cancel")
			Button(WalletFormWords.useDesign) {
				use(look)
				dismiss()
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(reading != nil)
			.accessibilityIdentifier("cardDesigns.use")
		}
		.onPasteCommand(of: IconPickerModel.pictureTypes) { take($0) }
		.onDrop(of: IconPickerModel.pictureTypes, isTargeted: $isDropTargeted) { providers in
			take(providers)
			return !providers.isEmpty
		}
		.fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.image]) { result in
			guard case .success(let file) = result else { return }
			read { try CardPictureFile.read(file) }
		}
		.takeover(item: $placing, size: .medium) { placing in
			CardPicturePlacer(placing: placing, kind: kind, words: words) { data in
				picture = data
				look.picture = data
			}
		}
		.tracksUnsavedEdits([look])
		.containerIdentifier("sheet.cardDesigns")
	}

	// MARK: The card

	private var preview: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			CardFace(CardArt(look), strip: .shown(words))
				.accessibilityHidden(true)
			if look.picture == nil {
				VStack(alignment: .leading, spacing: 0) {
					Text(design.name)
						.font(.text(.body, weight: .semibold))
						.foregroundStyle(.textPrimary)
					Text(design.colorways[colorway].name)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
						.accessibilityIdentifier("cardDesigns.colorway")
				}
				colors
			}
			Button(WalletFormWords.usePicture) { isChoosingFile = true }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("cardDesigns.usePicture")
			if let problem {
				ProblemNote(text: problem)
					.accessibilityIdentifier("cardDesigns.problem")
			}
			if look.picture != nil { PictureNote(kind: kind) }
		}
	}

	private var colorway: Int { min(Int(look.colorway), design.colorways.count - 1) }

	private var colors: some View {
		HStack(spacing: Spacing.s3) {
			ForEach(design.colorways.indices, id: \.self) { index in
				ColorwaySwatch(colorway: design.colorways[index], isChosen: index == colorway, isPointedAt: focus == .colors && index == (pointedColor ?? colorway)) {
					look.colorway = UInt32(index)
				}
			}
		}
		.padding(Spacing.s0)
		.focusable(interactions: .edit)
		.focusEffectDisabled()
		.focused($focus, equals: .colors)
		.onChange(of: focus) { pointedColor = nil }
		.onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
			let next = (pointedColor ?? colorway) + (press.key == .leftArrow ? -1 : 1)
			if design.colorways.indices.contains(next) { pointedColor = next }
			return .handled
		}
		.onKeyPress(.space) {
			look.colorway = UInt32(pointedColor ?? colorway)
			return .handled
		}
		.accessibilityElement(children: .contain)
	}

	// MARK: The designs

	private var steps: GridSteps {
		GridSteps(lanes: (picture == nil ? [] : [[Self.ownPicture]]) + shelves.map { $0.designs.map(\.id) }, columns: Self.columns)
	}

	private var tiles: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			SearchField(WalletFormWords.searchDesigns, text: $query, identifier: "cardDesigns.search")
			if shelves.isEmpty {
				EmptyState(WalletFormWords.noDesigns, symbol: "magnifyingglass") {
					Button("Clear Search") { query = "" }.buttonStyle(.secondary)
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				ScrollViewReader { scroller in
					ScrollView {
						LazyVStack(alignment: .leading, spacing: Spacing.s4) {
							if let picture, query.isEmpty {
								grid { tile(Self.ownPicture, art: CardArt(CardLook(design: look.design, colorway: 0, picture: picture)), name: WalletFormWords.yourPicture) { look.picture = picture } }
							}
							ForEach(shelves) { shelf in
								VStack(alignment: .leading, spacing: Spacing.s2) {
									Text(shelf.category.name)
										.font(.text(.caption))
										.foregroundStyle(.textSecondary)
										.accessibilityAddTraits(.isHeader)
									grid {
										ForEach(Array(shelf.designs.enumerated()), id: \.element.id) { index, design in
											tile(design.id, art: .design(id: design.id, colorway: 0), name: design.name, spoken: "\(design.words.day) \(AppIconWords.place(index + 1, of: shelf.designs.count))") { choose(design) }
										}
									}
								}
								.accessibilityElement(children: .contain)
								.accessibilityLabel(shelf.category.name)
							}
						}
						.padding(Self.ringRoom)
					}
					.focusable(interactions: .edit)
					.focusEffectDisabled()
					.focused($focus, equals: .tiles)
					.onChange(of: focus) { pointedAt = nil }
					.onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
						guard let next = steps.next(press.key, from: pointedAt ?? chosen) else { return .handled }
						pointedAt = next
						scroller.scrollTo(next)
						return .handled
					}
					.onKeyPress(.space) {
						let id = pointedAt ?? chosen
						if id == Self.ownPicture { look.picture = picture } else { choose(CardArt.design(id)) }
						return .handled
					}
					.onAppear { scroller.scrollTo(chosen, anchor: .center) }
				}
				.padding(-Self.ringRoom)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
	}

	private func grid(@ViewBuilder _ content: () -> some View) -> some View {
		LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s3), count: Self.columns), alignment: .leading, spacing: Spacing.s3, content: content)
	}

	private func tile(_ id: String, art: CardArt, name: String, spoken: String = "", choose: @escaping () -> Void) -> some View {
		let isChosen = chosen == id
		return Button {
			pointedAt = nil
			choose()
		} label: {
			CardFace(art, strip: .art)
				.overlay { CardRing(color: .focusRing, isShown: isChosen) }
				.overlay { CardRing(color: Color(nsColor: .keyboardFocusIndicatorColor), gap: Spacing.s1, isShown: focus == .tiles && (pointedAt ?? chosen) == id) }
				.contentShape(CardOutline())
				.motion(.instant, value: isChosen)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.id(id)
		.help(name)
		.accessibilityLabel(name)
		.accessibilityValue(spoken)
		.accessibilityAddTraits(isChosen ? .isSelected : [])
		.accessibilityIdentifier("cardDesigns.design.\(id)")
	}

	/// The color's place in the list is kept when the new design has one there.
	private func choose(_ design: CardDesign) {
		let colorway = Int(look.colorway) < design.colorways.count ? look.colorway : 0
		look = CardLook(design: design.id, colorway: colorway, picture: nil)
	}

	// MARK: The person's own picture

	private func take(_ providers: [NSItemProvider]) {
		read {
			let data = try await PickedPicture.contents(of: providers)
			return try await Task.detached(priority: .userInitiated) { try CardPictureFile.read(data) }.value
		}
	}

	private func read(_ picture: @escaping @Sendable () throws -> CGImage) {
		read { try await Task.detached(priority: .userInitiated, operation: picture).value }
	}

	/// A picture picked while another is still being read wins.
	private func read(_ picture: @escaping @MainActor () async throws -> CGImage) {
		let this = UUID()
		reading = this
		problem = nil
		Task {
			let result: Result<CGImage, any Error>
			do { result = .success(try await picture()) } catch { result = .failure(error) }
			guard reading == this else { return }
			reading = nil
			switch result {
			case .success(let image):
				let next = CardPicturePlacing(image)
				if next.crop.isTooSmall { problem = WalletFormWords.pictureTooSmall } else { placing = next }
			case .failure(let error): problem = WalletFormWords.pictureProblem(error)
			}
		}
	}
}

/// Where a picture on this kind of card goes.
struct PictureNote: View {
	let kind: CardKind

	var body: some View {
		Text(WalletFormWords.pictureNote(kind))
			.font(.text(.caption))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}
}

/// The ring around a chosen or focused card, on the page and never on the art.
struct CardRing: View {
	let color: Color
	var gap: CGFloat = Spacing.s0
	let isShown: Bool

	private static let width: CGFloat = 2

	var body: some View {
		CardOutline()
			.inset(by: -(gap + Self.width / 2))
			.stroke(color, lineWidth: Self.width)
			.opacity(isShown ? 1 : 0)
			.allowsHitTesting(false)
	}
}

/// One of a design's colors: its ground and its main ink, split down the diagonal.
private struct ColorwaySwatch: View {
	let colorway: CardColorway
	let isChosen: Bool
	let isPointedAt: Bool
	let choose: () -> Void

	private struct LowerHalf: Shape {
		func path(in rect: CGRect) -> Path {
			Path { path in
				path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
				path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
				path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
				path.closeSubpath()
			}
		}
	}

	var body: some View {
		Button(action: choose) {
			Circle()
				.fill(Color(colorway.ground))
				.overlay { LowerHalf().fill(Color(colorway.main)).clipShape(.circle) }
				.overlay { Circle().strokeBorder(Color.edgeControl) }
				.frame(width: Size.control, height: Size.control)
				.padding(Spacing.s0)
				.overlay { ring(.focusRing, outset: Spacing.s0).opacity(isChosen ? 1 : 0) }
				.overlay { ring(Color(nsColor: .keyboardFocusIndicatorColor), outset: Spacing.s1).opacity(isPointedAt ? 1 : 0) }
				.contentShape(.circle)
				.motion(.instant, value: isChosen)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.help(colorway.name)
		.accessibilityLabel(colorway.name)
		.accessibilityAddTraits(isChosen ? .isSelected : [])
		.accessibilityIdentifier("cardDesigns.color.\(colorway.name)")
	}

	private func ring(_ color: Color, outset: CGFloat) -> some View {
		Circle().strokeBorder(color, lineWidth: Spacing.s0).padding(-outset)
	}
}
