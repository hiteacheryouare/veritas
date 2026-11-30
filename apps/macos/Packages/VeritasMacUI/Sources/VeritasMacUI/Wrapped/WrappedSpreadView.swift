import SwiftUI
import VeritasDesign
import VeritasKit

/// One spread at canvas size: two facing pages, or one page across both
/// (design/wrapped-editorial.md, The format). It draws only the issue's own
/// text and figures, so the screen and every export show the same words.
struct WrappedSpreadView: View {
	let spread: WrappedSpread
	let palette: WrappedPalette
	/// The same spread in the other mode, with or without amounts, so each
	/// figure keeps the room of its longer form and Hide amounts never reflows.
	var twin: WrappedSpread?

	var body: some View {
		HStack(spacing: 0) {
			if spread.isFull, let page = spread.pages.first {
				WrappedPageView(page: page, side: .full, palette: palette)
					.environment(\.wrappedTwin, twin(of: page))
			} else {
				ForEach(Array(spread.pages.enumerated()), id: \.element.id) { index, page in
					WrappedPageView(page: page, side: index == 0 ? .left : .right, palette: palette)
						.environment(\.wrappedTwin, twin(of: page))
						.frame(width: WrappedCanvas.page.width)
				}
			}
		}
		.frame(width: WrappedCanvas.spread.width, height: WrappedCanvas.spread.height)
		.background(palette.paper)
		.overlay(alignment: .top) {
			if !spread.pages.contains(where: { $0.kind == .cover || $0.kind == .backCover }) {
				Rectangle().fill(palette.accent).frame(height: WrappedCanvas.band)
			}
		}
		.overlay {
			if !spread.isFull {
				Rectangle().fill(palette.rule).frame(width: 1)
			}
		}
		.overlay {
			if let edge = palette.edge {
				Rectangle().strokeBorder(edge, lineWidth: 1)
			}
		}
		.environment(\.colorScheme, palette.isDark ? .dark : .light)
		.accessibilityElement(children: .contain)
		.accessibilityLabel(spread.title)
		.accessibilityIdentifier("wrapped.spread.\(spread.id)")
	}

	private func twin(of page: WrappedPage) -> WrappedPage? {
		twin?.pages.first { $0.kind == page.kind }
	}
}

/// Where a page sits, which sets its margins, its folio and how its figure
/// is laid out beside or below its words.
enum WrappedSide {
	case left, right, full, single

	var leading: CGFloat {
		self == .right ? WrappedCanvas.spine : WrappedCanvas.outer
	}

	var trailing: CGFloat {
		self == .left ? WrappedCanvas.spine : WrappedCanvas.outer
	}
}

struct WrappedPageView: View {
	let page: WrappedPage
	let side: WrappedSide
	let palette: WrappedPalette

	var body: some View {
		content
			.padding(.top, WrappedCanvas.top)
			.padding(.bottom, WrappedCanvas.bottom)
			.padding(.leading, side.leading)
			.padding(.trailing, side.trailing)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			.background(isCover ? palette.brand : .clear)
			.overlay(alignment: .bottom) { folios }
			.foregroundStyle(isCover ? palette.onBrand : palette.ink)
			.accessibilityElement(children: .contain)
			.accessibilityIdentifier("wrapped.page.\(page.kind.rawValue)")
	}

	private var isCover: Bool {
		page.kind == .cover || page.kind == .backCover
	}

	@ViewBuilder private var content: some View {
		switch page.kind {
		case .cover: WrappedCover(page: page, palette: palette)
		case .backCover: WrappedBackCover(page: page, palette: palette)
		case .contents: WrappedContents(page: page, palette: palette)
		case .shape:
			VStack(alignment: .leading, spacing: 32) {
				WrappedPageWords(page: page, palette: palette)
				WrappedColumnChart(page: page, palette: palette)
			}
		default:
			if side == .full {
				HStack(alignment: .top, spacing: 80) {
					WrappedPageWords(page: page, palette: palette)
						.frame(width: 460, alignment: .leading)
					figure
				}
			} else {
				VStack(alignment: .leading, spacing: 32) {
					WrappedPageWords(page: page, palette: palette)
						.frame(maxWidth: 460, alignment: .leading)
					figure
				}
			}
		}
	}

	@ViewBuilder private var figure: some View {
		VStack(alignment: .leading, spacing: 24) {
			switch page.kind {
			case .ledger:
				WrappedTable(rows: page.rows, palette: palette, drawsShares: false)
				if !page.segments.isEmpty {
					WrappedProportionBar(segments: page.segments, palette: palette)
				}
			case .categories, .groups, .payees:
				WrappedTable(rows: page.rows, palette: palette, drawsShares: true)
			case .paidDown, .goals:
				WrappedTable(rows: page.rows, palette: palette, drawsShares: false)
			case .quietDays:
				if let calendar = page.calendar {
					WrappedCalendar(calendar: calendar, spoken: page.spoken ?? "", palette: palette)
				}
			case .netWorth:
				if !page.rows.isEmpty {
					WrappedTable(rows: page.rows, palette: palette, drawsShares: false)
				}
				if !page.points.isEmpty {
					WrappedLineChart(page: page, palette: palette)
				}
			default:
				EmptyView()
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.staged(4)
	}

	/// The page number in the outer corner beside the wordmark, or both across a full spread.
	private var folios: some View {
		HStack(spacing: 10) {
			if side != .right && side != .single {
				Text(String(page.number))
				WrappedFolioMark()
			}
			Spacer()
			if side == .right || side == .single {
				WrappedFolioMark()
				Text(String(page.number))
			} else if side == .full {
				WrappedFolioMark()
				Text(String(page.number + 1))
			}
		}
		.font(WrappedType.folio)
		.foregroundStyle(palette.accent)
		.padding(.leading, side.leading)
		.padding(.trailing, side.trailing)
		.padding(.bottom, 24)
		.opacity(page.number > 0 && page.kind != .cover && page.kind != .backCover ? 1 : 0)
		.accessibilityHidden(true)
	}
}

/// A page's words: its heading, headline, dek and hero figure.
private struct WrappedPageWords: View {
	let page: WrappedPage
	let palette: WrappedPalette
	@Environment(\.wrappedTwin) private var twin

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			if let heading = page.heading {
				Text(heading)
					.font(WrappedType.heading)
					.foregroundStyle(palette.accent)
					.accessibilityAddTraits(.isHeader)
			}
			if let headline = page.headline {
				WrappedTwinText(text: headline, twin: twin?.headline, id: "wrapped.headline")
					.font(WrappedType.headline)
					.lineSpacing(8)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityAddTraits(.isHeader)
			}
			if let dek = page.dek {
				WrappedTwinText(text: dek, twin: twin?.dek, id: "wrapped.dek")
					.font(WrappedType.dek)
					.lineSpacing(8)
					.foregroundStyle(palette.inkSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			if let hero = page.hero {
				WrappedTwinText(text: hero, twin: twin?.hero, id: "wrapped.hero")
					.font(WrappedType.hero)
					.foregroundStyle(palette.accent)
					.lineLimit(1)
					.minimumScaleFactor(0.5)
					.staged(3)
			}
		}
		.staged(0)
	}
}

/// Ranked or summary rows with hairlines between them, each ranked row
/// carrying a bar as long as the core's share.
private struct WrappedTable: View {
	let rows: [WrappedPage.Row]
	let palette: WrappedPalette
	let drawsShares: Bool
	@Environment(\.wrappedTwin) private var twin

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
				VStack(alignment: .leading, spacing: 6) {
					HStack(alignment: .firstTextBaseline, spacing: 16) {
						Text(row.label)
							.font(WrappedType.label)
							.lineLimit(1)
						Spacer(minLength: 16)
						WrappedTwinText(text: row.value, twin: twin?.rows.first { $0.id == row.id }?.value, alignment: .trailing)
							.font(WrappedType.figure)
							.lineLimit(1)
							.layoutPriority(1)
					}
					if let note = row.note {
						Text(note)
							.font(WrappedType.annotation)
							.foregroundStyle(palette.inkSecondary)
					}
					if drawsShares, let share = row.share {
						GeometryReader { proxy in
							Capsule()
								.fill(index == 0 ? palette.accent : palette.bar)
								.frame(width: max(2, proxy.size.width * CGFloat(max(share, 0)) / 1000))
						}
						.frame(height: 4)
						.accessibilityHidden(true)
					}
				}
				.padding(.vertical, 10)
				.overlay(alignment: .bottom) {
					if index < rows.count - 1 {
						Rectangle().fill(palette.rule).frame(height: 0.5)
					}
				}
				.accessibilityElement(children: .combine)
				.accessibilityIdentifier("wrapped.row.\(row.id)")
			}
		}
	}
}

/// One bar split by the core's shares: what was spent, and what was left over.
private struct WrappedProportionBar: View {
	let segments: [WrappedPage.Segment]
	let palette: WrappedPalette

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			GeometryReader { proxy in
				HStack(spacing: 2) {
					ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
						Rectangle()
							.fill(index == 0 ? palette.accent : palette.barSoft)
							.frame(width: max(0, proxy.size.width * CGFloat(segment.share) / 1000 - 1))
					}
				}
			}
			.frame(height: 14)
			HStack {
				ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
					if index > 0 { Spacer() }
					Text(segment.label)
						.font(WrappedType.annotation)
						.foregroundStyle(palette.inkSecondary)
				}
			}
		}
		.accessibilityElement(children: .combine)
		.accessibilityIdentifier("wrapped.proportion")
	}
}

private struct WrappedCover: View {
	let page: WrappedPage
	let palette: WrappedPalette

	var body: some View {
		VStack(alignment: .leading, spacing: 24) {
			VeritasLockup(capHeight: 22)
			Spacer()
			Text(page.headline ?? "")
				.font(WrappedType.coverYear)
				.tracking(-3)
				.accessibilityAddTraits(.isHeader)
				.accessibilityIdentifier("wrapped.headline")
			Rectangle()
				.fill(palette.onBrand)
				.frame(width: 48, height: 3)
				.accessibilityHidden(true)
			if let dek = page.dek {
				Text(dek)
					.font(WrappedType.dek)
					.lineSpacing(8)
					.foregroundStyle(palette.onBrandSecondary)
					.accessibilityIdentifier("wrapped.dek")
			}
		}
		.frame(maxHeight: .infinity, alignment: .bottomLeading)
		.staged(0)
	}
}

private struct WrappedBackCover: View {
	let page: WrappedPage
	let palette: WrappedPalette

	var body: some View {
		VStack(spacing: 32) {
			Spacer()
			WrappedStackedLockup(capHeight: 48)
			Spacer()
			VStack(spacing: 6) {
				Text(page.headline ?? "")
					.font(WrappedType.heading)
				if let dek = page.dek {
					Text(dek)
						.font(WrappedType.label)
						.foregroundStyle(palette.onBrandSecondary)
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

/// The issue's contents: each entry turns straight to its spread.
private struct WrappedContents: View {
	let page: WrappedPage
	let palette: WrappedPalette
	@Environment(\.wrappedOpen) private var open

	var body: some View {
		VStack(alignment: .leading, spacing: 24) {
			Text("Contents")
				.font(WrappedType.heading)
				.accessibilityAddTraits(.isHeader)
			VStack(alignment: .leading, spacing: 0) {
				ForEach(page.contents) { entry in
					Button {
						open?(entry.spread)
					} label: {
						HStack(alignment: .firstTextBaseline) {
							Text(entry.title).font(WrappedType.contents)
							Spacer()
							Text(String(entry.page))
								.font(WrappedType.folio)
								.foregroundStyle(palette.accent)
						}
						.frame(height: 32)
						.contentShape(.rect)
					}
					.buttonStyle(.plain)
					.accessibilityLabel("\(entry.title), page \(entry.page)")
					.accessibilityIdentifier("wrapped.contents.\(entry.spread)")
				}
			}
			.frame(maxWidth: 380)
		}
		.staged(0)
	}
}

/// design/brand's stacked lockup: the coin twice the cap height, centred
/// 0.42 cap heights above the wordmark.
private struct WrappedStackedLockup: View {
	let capHeight: CGFloat

	var body: some View {
		VStack(spacing: capHeight * 0.42) {
			CoinMark()
				.frame(width: capHeight * 2, height: capHeight * 2)
			Wordmark()
				.frame(width: Wordmark.aspectRatio * capHeight, height: capHeight)
		}
		.accessibilityElement()
		.accessibilityLabel("Veritas")
	}
}

/// The traced wordmark beside a folio, above design/brand's 10 px minimum cap height.
struct WrappedFolioMark: View {
	static let capHeight: CGFloat = 11

	var body: some View {
		Wordmark()
			.frame(width: Wordmark.width(capHeight: Self.capHeight), height: Wordmark.height(capHeight: Self.capHeight))
			.accessibilityHidden(true)
	}
}

/// A figure that holds the room of its other form, with or without amounts,
/// behind it, so switching modes cross-fades in place (design/wrapped-editorial.md, Hide amounts).
private struct WrappedTwinText: View {
	let text: String
	let twin: String?
	var alignment: Alignment = .topLeading
	var id: String?

	var body: some View {
		ZStack(alignment: alignment) {
			if let twin, twin != text {
				Text(twin)
					.hidden()
					.accessibilityHidden(true)
			}
			Text(text)
				.valueChange(text)
				.accessibilityIdentifier(id ?? "")
		}
	}
}

extension EnvironmentValues {
	/// The page in the other mode, whose figures set each figure's room.
	@Entry var wrappedTwin: WrappedPage? = nil
	/// Turns to a spread by its index, from the contents page.
	@Entry var wrappedOpen: ((Int) -> Void)? = nil
	/// The spread is being seen for the first time this session, so its parts
	/// arrive in order (design/wrapped-editorial.md, first-view entrance).
	@Entry var wrappedEntrance = false
}

extension View {
	/// One part of a spread's first-view entrance, `step` staggers in.
	func staged(_ step: Int) -> some View {
		modifier(Staged(step: step))
	}
}

private struct Staged: ViewModifier {
	let step: Int
	@Environment(\.wrappedEntrance) private var entrance
	@State private var isIn: Bool?

	func body(content: Content) -> some View {
		content
			.shown(isIn ?? !entrance, .staged(step))
			.onAppear { isIn = true }
	}
}
