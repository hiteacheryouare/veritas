import SwiftUI

/// The words and figure on a card's strip, ready to show.
public struct CardStrip: Equatable, Sendable {
	public let name: String
	/// The name is only an example, so it's drawn as a prompt is.
	public let isExampleName: Bool
	public let caption: String?
	/// The caption is about the card's date: a clock, in the warning ink.
	public let captionWarns: Bool
	public let figure: String?
	/// The word under the figure, "left" or "owed".
	public let figureWord: String?
	/// What the pointer finds: the whole name, and a date the caption has no room for.
	public let help: String

	public init(name: String, isExampleName: Bool = false, caption: String? = nil, captionWarns: Bool = false, figure: String? = nil, figureWord: String? = nil, displacedDate: String? = nil) {
		self.name = name
		self.isExampleName = isExampleName
		self.caption = caption
		self.captionWarns = captionWarns
		self.figure = figure
		self.figureWord = figureWord
		help = [name, displacedDate].compactMap(\.self).joined(separator: "\n")
	}
}

/// A real card's outline: its corner grows with its width.
public struct CardOutline: InsettableShape {
	private var inset: CGFloat = 0

	public init() {}

	public func path(in rect: CGRect) -> Path {
		let corner = max(rect.width * CardPen.corner / CardPen.size.width - inset, 0)
		return Path(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerRadius: corner)
	}

	public func inset(by amount: CGFloat) -> CardOutline {
		var outline = self
		outline.inset += amount
		return outline
	}
}

/// One card from a person's wallet (design/components.md, Card face): art, and a solid strip along
/// the bottom with the words and the figure. As wide as the space it is given, in a real card's shape.
public struct CardFace: View {
	/// `.art` is the whole card with nothing on it, for a place with the name and figure beside it.
	public enum Strip: Equatable, Sendable {
		case art
		case shown(CardStrip)
		/// Its colors with no words yet.
		case loading
	}

	let art: CardArt
	let strip: Strip
	let stripOpacity: Double
	let isPutAway: Bool
	let isRaised: Bool
	let lamp: CardLamp?
	let postmark: CardPostmark?
	@Environment(\.colorScheme) private var scheme
	@Environment(\.colorSchemeContrast) private var contrast

	public init(_ art: CardArt, strip: Strip, stripOpacity: Double = 1, isPutAway: Bool = false, isRaised: Bool = false, lamp: CardLamp? = nil, postmark: CardPostmark? = nil) {
		self.art = art
		self.postmark = postmark
		self.lamp = lamp
		self.strip = strip
		self.stripOpacity = stripOpacity
		self.isRaised = isRaised
		self.isPutAway = isPutAway
	}

	public static let shape = CardPen.size.width / CardPen.size.height

	private var tints: CardTints? { art.tints(isDark: scheme == .dark) }

	public var body: some View {
		let outline = CardOutline()
		Color.clear
			.aspectRatio(Self.shape, contentMode: .fit)
			.overlay {
				// The art stops where the strip starts, so none of it shows at the strip's rounded corners.
				CardArtView(art: art)
					.overlay { if let lamp { LampLight(art: art, lamp: lamp) } }
					.saturation(isPutAway ? 0.35 : 1)
					.mask(alignment: .top) {
						Rectangle().padding(.bottom, strip == .art || stripOpacity < 1 ? 0 : Size.cardStrip)
					}
			}
			.overlay {
				if let postmark {
					PostmarkedArt(postmark: postmark, ground: tints?.ground)
						.padding(.bottom, strip == .art ? 0 : Size.cardStrip)
				}
			}
			.overlay(alignment: .bottom) { stripView.compositingGroup().opacity(stripOpacity) }
			.clipShape(outline)
			.overlay { outline.strokeBorder(contrast == .increased ? Color.edgeControl : Color.edgeGrouped) }
			.background { outline.fill(Color.surfaceGrouped).shadow(isRaised ? .raisedCard : .card) }
	}

	@ViewBuilder private var stripView: some View {
		switch strip {
		case .art:
			EmptyView()
		case .loading:
			background.frame(height: Size.cardStrip)
		case .shown(let words):
			CardStripView(words: words, text: tints.map { Color($0.stripText) } ?? .textPrimary, secondary: tints.map { Color($0.stripSecondary) } ?? .textSecondary)
				.background(background)
		}
	}

	private var background: Color { tints.map { Color($0.strip) } ?? .surfaceGrouped }
}

/// The cancellation on a card with nothing left on it. It lands at `start`, or is already there.
public struct CardPostmark: Equatable, Sendable {
	public let words: String
	public let start: Date?

	public init(_ words: String, start: Date? = nil) {
		self.words = words
		self.start = start
	}
}

private struct PostmarkedArt: View {
	let postmark: CardPostmark
	let ground: CardInk?

	/// White ink on a dark card, black on a light one, each over a soft edge of the other so it reads on any picture.
	private var isOnDark: Bool { (ground?.oklch.l ?? 0) < 0.66 }

	var body: some View {
		let ink = isOnDark ? Color.textOnBrand : .textPaper, backing = isOnDark ? Color.textPaper : .textOnBrand
		GeometryReader { card in
			let height = min(card.size.height * 0.62, card.size.width * 0.8 / Postmark.aspectRatio)
			PlayedOnce(from: postmark.start, length: Postmark.length) { time in
				Postmark(postmark.words, height: height, ink: ink, plate: backing.opacity(0.8), time: time)
			}
			.shadow(color: backing.opacity(0.7), radius: 1.5)
			.rotationEffect(.degrees(-9))
			.position(x: card.size.width * 0.54, y: card.size.height * 0.5)
		}
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

/// A card's outline and strip with nothing behind them, for placing a picture under them.
public struct CardFrame: View {
	let words: CardStrip

	public init(_ words: CardStrip) {
		self.words = words
	}

	public var body: some View {
		Color.clear
			.aspectRatio(CardFace.shape, contentMode: .fit)
			.overlay(alignment: .bottom) {
				CardStripView(words: words, text: .textPrimary, secondary: .textSecondary).background(Color.surfaceGrouped)
			}
			.clipShape(CardOutline())
			.overlay { CardOutline().strokeBorder(Color.edgeControl) }
	}
}

private struct CardStripView: View {
	let words: CardStrip
	let text: Color
	let secondary: Color

	var body: some View {
		VStack(spacing: 0) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				Text(words.name)
					.font(.text(.body, weight: .semibold))
					.foregroundStyle(words.isExampleName ? secondary : text)
					.lineLimit(1)
					.truncationMode(.tail)
					.frame(maxWidth: .infinity, alignment: .leading)
				Text(words.figure ?? " ")
					.font(.figures(.title, weight: .semibold))
					.foregroundStyle(text)
					.valueChange(words.figure ?? "")
					.lineLimit(1)
					.fixedSize()
					.layoutPriority(1)
			}
			// Its own row, so a long figure never cuts the date off.
			HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
				caption
					.layoutPriority(words.captionWarns ? 1 : 0)
				Spacer(minLength: 0)
				if words.figure != nil {
					Text(words.figureWord ?? " ")
						.font(.text(.caption))
						.foregroundStyle(secondary)
						.lineLimit(1)
				}
			}
		}
		.padding(.horizontal, 14)
		.padding(.bottom, 7)
		.frame(height: Size.cardStrip, alignment: .bottom)
		.help(words.help)
	}

	private var caption: some View {
		HStack(spacing: Spacing.s1) {
			if words.captionWarns {
				Image(systemName: "clock").imageScale(.small)
			}
			Text(words.caption ?? " ")
		}
		.font(.text(.caption))
		.foregroundStyle(words.captionWarns ? Color.tone(.warning, .ink) : secondary)
		.lineLimit(1)
	}
}

/// The art alone, from the cache. Until it is drawn the card is its flat ground, never a spinner.
public struct CardArtView: View {
	let art: CardArt
	let isMini: Bool
	/// The lamp shows a card's other form: the lamp's in light mode, the day's in dark.
	let showsOtherForm: Bool
	@State private var width: CGFloat = 0
	@State private var drawn: Drawn?
	@Environment(\.colorScheme) private var scheme
	@Environment(\.displayScale) private var scale
	@Environment(\.rendersOffscreen) private var rendersOffscreen

	private struct Drawn {
		let key: CardArtCache.Key
		let image: CGImage
	}

	public init(art: CardArt, isMini: Bool = false, showsOtherForm: Bool = false) {
		self.art = art
		self.isMini = isMini
		self.showsOtherForm = showsOtherForm
	}

	private var isDark: Bool { (scheme == .dark) != showsOtherForm }

	private var key: CardArtCache.Key? {
		guard case .design(let id, let colorway) = art, width > 0 else { return nil }
		return CardArtCache.Key(design: id, colorway: colorway, isDark: isDark, width: width, scale: scale, isMini: isMini)
	}

	/// The size and form asked for, or the closest one already drawn while that is on its way.
	private var image: CGImage? {
		if case .picture(_, let picture) = art { return picture.image }
		guard let key else { return nil }
		if let ready = rendersOffscreen ? CardArtCache.image(key) : CardArtCache.shared.nearest(key) { return ready }
		return drawn.flatMap { $0.key.isSameCard(as: key) ? $0.image : nil }
	}

	public var body: some View {
		(art.tints(isDark: isDark).map { Color($0.ground) } ?? .surfaceGrouped)
			.overlay {
				if let image {
					Image(decorative: image, scale: 1)
						.resizable()
						.interpolation(.high)
						.scaledToFill()
				}
			}
			.clipped()
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
			.task(id: key) {
				guard let key, let image = await CardArtCache.shared.picture(key) else { return }
				drawn = Drawn(key: key, image: image)
			}
			.accessibilityHidden(true)
	}
}

extension View {
	/// Has these cards drawn by the time a page shows them.
	public func drawsCardsEarly(_ arts: [CardArt]) -> some View {
		modifier(EarlyCards(arts: arts))
	}
}

private struct EarlyCards: ViewModifier {
	let arts: [CardArt]
	@Environment(\.colorScheme) private var scheme
	@Environment(\.rendersOffscreen) private var rendersOffscreen

	private struct Request: Equatable {
		let arts: [CardArt]
		let isDark: Bool
	}

	func body(content: Content) -> some View {
		let request = Request(arts: arts, isDark: scheme == .dark)
		content.task(id: request) {
			guard !rendersOffscreen else { return }
			await CardArtCache.shared.drawEarly(request.arts, isDark: request.isDark)
		}
	}
}

/// A card in a sidebar row: its shape alone says what it is.
public struct CardMini: View {
	let art: CardArt

	public init(_ art: CardArt) {
		self.art = art
	}

	public var body: some View {
		let outline = CardOutline.mini
		CardArtView(art: art, isMini: true)
			.frame(width: Size.cardMini, height: 14)
			.clipShape(outline)
			.overlay { outline.strokeBorder(Color.edgeControl) }
	}
}

private extension CardOutline {
	/// A real card's corner is under a point at this size, which reads as square.
	static let mini = RoundedRectangle(cornerRadius: 2)
}

extension Color {
	public init(_ ink: CardInk) {
		self.init(.sRGB, red: ink.red, green: ink.green, blue: ink.blue)
	}
}
