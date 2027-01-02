import SwiftUI
import VeritasDesign

/// One figure in a page's summary. The words and the figure arrive ready to show.
struct SummaryFigure: Identifiable {
	enum Value {
		case loading
		/// `qualifier` leads the figure ("About"). A range passes both ends in `lines`, so it breaks before "to".
		case figure(String, qualifier: String? = nil, lines: [String] = [])
		/// Why there is no figure, in the core's words.
		case none(String)
		/// What to do to get a figure. It runs `action`.
		case link(String)
	}

	let id: String
	let label: String
	var value: Value
	/// False when the figure says it all on screen and the label is only for VoiceOver.
	var showsLabel = true
	var note: String?
	var color: Color = .textPrimary
	/// What VoiceOver reads in place of the figure as drawn.
	var spoken: String?
	var help: (term: String, text: String)?
	var action: (() -> Void)?
	/// Opens under the figure that `action` belongs to.
	var popover: (isPresented: Binding<Bool>, content: () -> AnyView)?
	/// A second caption line that opens the page it's about.
	var noteLink: (text: String, open: () -> Void)?
}

/// The figures a page leads with (design/components.md, Page summary). `lead` has one that
/// matters most, `even` has two to four of the same weight. Figures never shrink or shorten:
/// when they don't fit side by side they move under each other.
struct PageSummary<Details: View>: View {
	enum Kind {
		/// `warns` puts the context in the overspent ink with its symbol.
		case lead(SummaryFigure, supporting: [SummaryFigure] = [], context: String? = nil, warns: Bool = false)
		case even([SummaryFigure])
	}

	let name: String
	let kind: Kind
	/// Stands at the end of a `lead`, or under its figures when they need the room.
	let trailing: AnyView?
	/// Leaves `trailing` out of a page too narrow to stand it beside the figures.
	let trailingNeedsRoom: Bool
	let details: Details

	init(_ name: String, _ kind: Kind, trailing: AnyView? = nil, trailingNeedsRoom: Bool = false, @ViewBuilder details: () -> Details) {
		self.name = name
		self.kind = kind
		self.trailing = trailing
		self.trailingNeedsRoom = trailingNeedsRoom
		self.details = details()
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s3) {
			switch kind {
			case .lead(let figure, let supporting, let context, let warns):
				lead(figure, supporting, context, warns)
			case .even(let figures):
				even(figures)
			}
			details
		}
		.padding(Spacing.s4)
		.frame(maxWidth: .infinity, alignment: .leading)
		.cardSurface()
		.accessibilityElement(children: .contain)
		.accessibilityLabel(name)
	}

	private func lead(_ figure: SummaryFigure, _ supporting: [SummaryFigure], _ context: String?, _ warns: Bool) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .top, spacing: Spacing.s5) {
					HStack(alignment: .summaryFigure, spacing: 0) {
						SummaryFigureView(figure: figure, size: .display)
						Spacer(minLength: supporting.isEmpty ? 0 : Spacing.s5)
						HStack(alignment: .summaryFigure, spacing: Spacing.s5) {
							ForEach(supporting) { SummaryFigureView(figure: $0, size: .title) }
						}
					}
					trailing
				}
				if let trailing {
					HStack(alignment: .top, spacing: Spacing.s5) {
						VStack(alignment: .leading, spacing: Spacing.s3) {
							SummaryFigureView(figure: figure, size: .display)
							HStack(alignment: .top, spacing: Spacing.s5) {
								ForEach(supporting) { SummaryFigureView(figure: $0, size: .title) }
							}
						}
						Spacer(minLength: 0)
						trailing
					}
				}
				VStack(alignment: .leading, spacing: Spacing.s3) {
					SummaryFigureView(figure: figure, size: .display)
					HStack(alignment: .top, spacing: Spacing.s5) {
						ForEach(supporting) { SummaryFigureView(figure: $0, size: .title) }
					}
					if !trailingNeedsRoom { trailing }
				}
				VStack(alignment: .leading, spacing: Spacing.s3) {
					SummaryFigureView(figure: figure, size: .display)
					ForEach(supporting) { SummaryFigureView(figure: $0, size: .title) }
					if !trailingNeedsRoom { trailing }
				}
			}
			if let context {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
					if warns, let symbol = VeritasDesign.MoneyTone.overspent.symbol {
						Image(systemName: symbol).imageScale(.small).accessibilityHidden(true)
					}
					Text(context)
				}
					.font(.text(.body))
					.foregroundStyle(warns ? Color.moneyOverspent : Color.textSecondary)
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
	}

	private func even(_ figures: [SummaryFigure]) -> some View {
		ViewThatFits(in: .horizontal) {
			row(figures)
			VStack(alignment: .leading, spacing: Spacing.s3) {
				ForEach(Array(stride(from: 0, to: figures.count, by: 2)), id: \.self) { start in
					if start > 0 { Rectangle().fill(Color.edgeGrouped).frame(height: 1) }
					row(Array(figures[start..<min(start + 2, figures.count)]))
				}
			}
			VStack(alignment: .leading, spacing: Spacing.s3) {
				ForEach(Array(figures.enumerated()), id: \.element.id) { index, figure in
					if index > 0 { Rectangle().fill(Color.edgeGrouped).frame(height: 1) }
					SummaryFigureView(figure: figure, size: .title)
				}
			}
		}
	}

	private func row(_ figures: [SummaryFigure]) -> some View {
		EvenColumns(spacing: Spacing.s4) {
			ForEach(Array(figures.enumerated()), id: \.element.id) { index, figure in
				SummaryFigureView(figure: figure, size: .title)
					.padding(.leading, index > 0 ? Spacing.s4 : 0)
					.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
					.overlay(alignment: .leading) {
						if index > 0 { Rectangle().fill(Color.edgeGrouped).frame(width: 1) }
					}
			}
		}
	}
}

extension PageSummary where Details == EmptyView {
	init(_ name: String, _ kind: Kind, trailing: AnyView? = nil) {
		self.init(name, kind, trailing: trailing) { EmptyView() }
	}
}

private extension VerticalAlignment {
	enum SummaryFigureLine: AlignmentID {
		static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.firstTextBaseline] }
	}

	/// The figure's own baseline, whatever stands under it.
	static let summaryFigure = VerticalAlignment(SummaryFigureLine.self)
}

private struct SummaryFigureView: View {
	let figure: SummaryFigure
	let size: TextSize
	@State private var isHovering = false

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			HStack(spacing: Spacing.s1) {
				if figure.showsLabel {
					Text(figure.label)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityHidden(true)
				}
				if let help = figure.help {
					WhatsThis(help.term, help.text)
						.padding(.vertical, -Spacing.s1)
				}
			}
			if case .link(let title) = figure.value, let action = figure.action {
				HStack(alignment: .firstTextBaseline, spacing: 0) {
					Text(" ")
						.font(.figures(size, weight: .semibold))
						.frame(width: 0)
						.accessibilityHidden(true)
					Button(title, action: action)
						.buttonStyle(.accentLink)
						.font(.text(.body, weight: .medium))
						.fixedSize()
						.accessibilityLabel("\(figure.label), \(title)")
						.accessibilityIdentifier(figure.id)
						.modifier(FigurePopover(popover: figure.popover))
				}
				.alignmentGuide(.summaryFigure) { $0[.firstTextBaseline] }
				if let note = figure.note {
					Text(note)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			} else if let action = figure.action {
				Button(action: action) { value }
					.buttonStyle(.plain)
					.background {
						RoundedRectangle(cornerRadius: Radius.field)
							.fill(isHovering ? Color.surfaceHover : .clear)
							.padding(.horizontal, -Spacing.s1)
					}
					.onHover { isHovering = $0 }
					.motion(.instant, value: isHovering)
					.pageKeyPress(.return) { action(); return .handled }
					.modifier(FigurePopover(popover: figure.popover))
			} else {
				value
			}
			if let link = figure.noteLink {
				Button(action: link.open) {
					Text(link.text)
						.font(.text(.caption))
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
				}
				.buttonStyle(.accentLink)
				.accessibilityIdentifier("\(figure.id).note")
			}
		}
		.reportsFrame(figure.id)
	}

	private var value: some View {
		VStack(alignment: .leading, spacing: Spacing.s0) {
			Group {
				switch figure.value {
				case .loading:
					Text(" ").font(.figures(size, weight: .semibold))
				case .figure(let text, let qualifier, let lines):
					ViewThatFits(in: .horizontal) {
						drawn(text, qualifier)
						if !lines.isEmpty {
							VStack(alignment: .leading, spacing: 0) {
								ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
									drawn(line, index == 0 ? qualifier : nil)
								}
							}
						}
					}
					.rowFigureChange(text)
				case .none(let reason), .link(let reason):
					Text(reason)
						.font(.text(.heading, weight: .semibold))
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			.alignmentGuide(.summaryFigure) { $0[.firstTextBaseline] }
			if let note = figure.note {
				Text(note)
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.foregroundStyle(figure.color)
		.contentShape(.rect)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(figure.label)
		.accessibilityValue(spoken)
		.accessibilityAddTraits(figure.action == nil ? .isStaticText : [])
		.accessibilityIdentifier(figure.id)
	}

	private func drawn(_ text: String, _ qualifier: String?) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s1) {
			if let qualifier {
				Text(qualifier)
					.font(.text(.body))
					.foregroundStyle(.textSecondary)
			}
			Text(text).font(.figures(size, weight: .semibold))
		}
		.fixedSize()
	}

	private var spoken: String {
		let value = switch figure.value {
		case .loading: ""
		case .figure(let text, let qualifier, _): figure.spoken ?? [qualifier, text].compactMap(\.self).joined(separator: " ")
		case .none(let reason), .link(let reason): reason
		}
		return [value, figure.note].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
	}
}

private struct FigurePopover: ViewModifier {
	let popover: (isPresented: Binding<Bool>, content: () -> AnyView)?

	func body(content: Content) -> some View {
		if let popover {
			content.veritasPopover(isPresented: popover.isPresented, arrowEdge: .bottom) { popover.content() }
		} else {
			content
		}
	}
}

/// Columns of one width. It asks for as much as its widest column needs times the count,
/// so `ViewThatFits` never picks a row whose widest figure would spill into the next column.
private struct EvenColumns: Layout {
	let spacing: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
		let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
		let needed = widest * CGFloat(subviews.count) + spacing * CGFloat(max(subviews.count - 1, 0))
		let width = max(needed, proposal.replacingUnspecifiedDimensions(by: CGSize(width: needed, height: 0)).width)
		let column = columnWidth(width, count: subviews.count)
		let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
		return CGSize(width: proposal.width == nil ? needed : width, height: height)
	}

	func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
		let column = columnWidth(bounds.width, count: subviews.count)
		for (index, subview) in subviews.enumerated() {
			subview.place(
				at: CGPoint(x: bounds.minX + (column + spacing) * CGFloat(index), y: bounds.minY),
				proposal: ProposedViewSize(width: column, height: bounds.height)
			)
		}
	}

	private func columnWidth(_ width: CGFloat, count: Int) -> CGFloat {
		(width - spacing * CGFloat(max(count - 1, 0))) / CGFloat(max(count, 1))
	}
}
