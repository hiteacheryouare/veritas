import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Money flow (R-REP-6, ST-8, design/mockups/sankey.html). Each
/// node opens its transactions; Shortfall explains itself instead.
struct SankeyScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: SankeyModel
	@State private var drilldown: DrilldownModel?
	@State private var isChoosingRange = false
	@State private var pageHeight: CGFloat = 0
	@FocusState private var hasKeyFocus: Bool

	private var isEmpty: Bool { model.report?.nodes.isEmpty == true }

	/// As tall as the window leaves under the summary, and never shorter than it can be read.
	private var canvasHeight: CGFloat { max(pageHeight - 200, 420) }

	private func figure(_ line: NetProfitLine, _ section: ReportSection) -> SummaryFigure {
		SummaryFigure(id: "sankey.\(line)", label: ReportWords.line(line), value: .figure(model.format.amount(section.total)))
	}

	init(workspace: WorkspaceModel, model: SankeyModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? SankeyModel(workspace: workspace))
	}

	var body: some View {
		PageScaffold(explainer: ReportCardWords.sankeyExplainer) {
			if let figures = model.figures, !isEmpty {
				PageSummary(Screen.sankey.title, .even([
					figure(.income, figures.income), figure(.expenses, figures.expenses),
					figure(.debtPaydown, figures.debtPaydown), figure(.savings, figures.savings)
				]))
			}
		} sections: {
			if let report = model.report, !isEmpty {
				SankeyCanvas(report: report, format: model.format) { node in
					drilldown = model.drilldown(node)
				}
				.frame(height: canvasHeight)
				.padding(.vertical, Spacing.s2)
				.padding(.horizontal, Spacing.s4)
				.cardSurface()
			}
		}
		.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
		.overlay {
			if isEmpty { 
				EmptyState("No income or spending in \(model.title)")
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.containerIdentifier("screenState")
			 }
		}
		.dimsWhileReloading(model.isLoading && model.report != nil)
		.loads(model.report == nil, failure: model.failure, in: workspace) { await model.load() }
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
		.pageSwallowsArrows()
		.focusedSceneValue(\.budgetMonths, BudgetMonthActions(
			canGoBack: true,
			canGoForward: model.canGoForward,
			previous: { Task { await model.previous() } },
			next: { Task { await model.next() } }
		))
		.navigationTitle(Screen.sankey.title)
		.toolbar {
			ToolbarItem(placement: .navigation) { ReportBackButton(workspace: workspace) }
			ToolbarItem(placement: .navigation) {
				PeriodStepper(model.title, canGoForward: model.canGoForward, previous: { Task { await model.previous() } }, next: { Task { await model.next() } }, id: "sankey")
			}
			ToolbarItem(placement: .primaryAction) {
				SpanPicker(selection: model.span, choices: SankeySpan.allCases, title: \.title, id: "sankey.range") { span in
					if span == .custom {
						isChoosingRange = true
					} else {
						Task { await model.choose(span) }
					}
				}
				.veritasPopover(isPresented: $isChoosingRange, arrowEdge: .bottom) {
					MonthRangePicker(period: model.period, thisMonth: model.thisMonth) { first, last in
						isChoosingRange = false
						Task { await model.setCustom(first: first, last: last) }
					}
				}
			}
			ToolbarItem(placement: .primaryAction) {
				MoreMenu(identifier: "report.more") { PinMenuButton(model: workspace, pin: .report(.sankey)) }
			}
		}
		.takeover(item: $drilldown, size: .large) { DrilldownSheet(model: $0) }
		.task(id: workspace.changeCount) { await model.load() }
		.onFiscalYearChange { await model.fiscalYearChanged() }
		.containerIdentifier("screen.sankey")
	}
}

/// The Sankey drawn calm, with nothing lit. Hovering anywhere on a node or
/// ribbon lights its path and shows its amount; clicking opens its
/// transactions (a ribbon opens the node it carries money for), and
/// Shortfall explains itself instead.
struct SankeyCanvas: View {
	let report: SankeyReport
	let format: MoneyFormat
	let open: (SankeyNode) -> Void
	/// Each node's color, worked out once per report rather than on every redraw.
	private let tokens: [ColorToken]

	init(report: SankeyReport, format: MoneyFormat, open: @escaping (SankeyNode) -> Void) {
		self.report = report
		self.format = format
		self.open = open
		tokens = Self.tokens(for: report)
	}
	@State private var hovered: SankeyTarget?
	@State private var pointer: CGPoint = .zero
	@State private var explaining: Int?
	@FocusState private var focused: SankeyTarget?
	/// A ribbon of the focused node, chosen with the arrow keys.
	@State private var along: (node: Int, flow: Int)?

	/// The ribbon the arrow keys chose from the focused node, if any.
	private var chosen: SankeyTarget? {
		guard let along, focused == .node(along.node) else { return nil }
		return .flow(along.flow)
	}

	/// The pointer wins once it moves; an arrow key hands the light back to the ribbon it chose.
	private var shown: SankeyTarget? { hovered ?? chosen ?? focused }

	var body: some View {
		GeometryReader { proxy in
			let layout = SankeyLayout(report: report, size: proxy.size)
			let lit = shown.map { SankeyHighlight($0, links: layout.links) }
			let labels = layout.labels(report: report, size: proxy.size, format: format, measure: SankeyLabelFonts.measure)
			ZStack(alignment: .topLeading) {
				Canvas { context, _ in
					for ribbon in layout.ribbons {
						let opacity = lit.map { $0.flows.contains(ribbon.flow) ? 0.55 : 0.12 } ?? 0.28
						context.fill(Path(ribbon.outline), with: .color(Color(tokens[Int(ribbon.to)]).opacity(opacity)))
					}
					for node in layout.nodes {
						let shape = Path(roundedRect: node.rect, cornerRadius: Radius.bar)
						let isLit = lit?.nodes.contains(node.index) ?? false
						let dimmed = lit != nil && !isLit
						let isShown = isLit && shown == .node(node.index)
						context.fill(shape, with: .color(isShown ? .textPrimary : Color(tokens[node.index]).opacity(dimmed ? 0.45 : 1)))
						if !isShown {
							context.stroke(shape, with: .color(Color.chartEdge(tokens[node.index]).opacity(dimmed ? 0.45 : 1)), lineWidth: 1)
						}
					}
				}
				ForEach(labels, id: \.node) { placed in
					label(report.nodes[placed.node], placed)
				}
				ForEach(layout.nodes, id: \.index) { placed in
					nodeElement(report.nodes[placed.index], placed, layout: layout)
				}
				ForEach(layout.ribbons, id: \.flow) { ribbon in
					flowElement(ribbon)
				}
				if let shown, let readout = report.readout(shown) {
					let anchor = hovered == nil ? focusAnchor(layout) : pointer
					SankeyReadoutView(readout: readout, format: format)
						.position(x: min(max(anchor.x, 120), proxy.size.width - 120), y: max(anchor.y - 36, 20))
						.allowsHitTesting(false)
				}
				if let explaining, layout.nodes.indices.contains(explaining) {
					let rect = layout.nodes[explaining].rect
					Color.clear
						.frame(width: rect.width, height: rect.height)
						.position(x: rect.midX, y: rect.midY)
						.veritasPopover(isPresented: Binding(get: { self.explaining != nil }, set: { if !$0 { self.explaining = nil } })) { explanation(report.nodes[explaining]) }
						.allowsHitTesting(false)
				}
			}
			.contentShape(.rect)
			.onChange(of: focused) { along = nil }
			.onChange(of: report) {
				along = nil
				hovered = nil
			}
			.onContinuousHover { phase in
				switch phase {
				case .active(let location):
					pointer = location
					hovered = layout.target(at: location) ?? SankeyLabelPlacer.node(at: location, in: labels).map(SankeyTarget.node)
				case .ended:
					hovered = nil
				}
			}
			.onTapGesture(coordinateSpace: .local) { location in
				if let target = layout.target(at: location) { activate(target) }
			}
		}
		.accessibilityElement(children: .contain)
		.accessibilityLabel("Where the money that came in ended up")
		.accessibilityIdentifier("sankey.canvas")
	}

	private func activate(_ target: SankeyTarget) {
		guard let node = report.drillNode(target) else { return }
		if node.key.kind == .shortfall {
			explaining = report.nodes.firstIndex(of: node)
		} else if ReportWords.drillAction(for: node) != nil {
			open(node)
		}
	}

	private static func answersAPress(_ node: SankeyNode) -> Bool {
		node.key.kind == .shortfall || ReportWords.drillAction(for: node) != nil
	}

	private func focusAnchor(_ layout: SankeyLayout) -> CGPoint {
		switch chosen ?? focused {
		case .node(let index):
			guard let node = layout.nodes.first(where: { $0.index == index }) else { return .zero }
			return CGPoint(x: node.rect.midX, y: node.rect.minY)
		case .flow(let index):
			guard let ribbon = layout.ribbons.first(where: { $0.flow == index }) else { return .zero }
			return Self.middle(of: ribbon)
		case nil:
			return .zero
		}
	}

	/// The node's button: Tab reaches it with keyboard navigation on, the arrow
	/// keys walk its ribbons, and Space or a click opens what is lit. Hover stays
	/// with the canvas underneath.
	private func nodeElement(_ node: SankeyNode, _ placed: SankeyLayout.Node, layout: SankeyLayout) -> some View {
		let height = max(placed.rect.height, 12)
		return Button {
			activate(chosen ?? .node(placed.index))
		} label: {
			Color.clear
				.frame(width: placed.rect.width + 10, height: height)
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.focused($focused, equals: .node(placed.index))
		.pageKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
			guard press.modifiers.isDisjoint(with: BudgetKeys.chordKeys),
				let flow = Self.ribbon(after: chosen, from: placed.index, key: press.key, in: layout.ribbons.map(Step.init)) else { return .ignored }
			along = (placed.index, flow)
			hovered = nil
			SelectionSpeech.say(layout.ribbons.first { $0.flow == flow }.map(spoken))
			return .handled
		}
		.pageKeyPress(.escape) {
			guard chosen != nil else { return .ignored }
			along = nil
			return .handled
		}
		.position(x: placed.rect.midX, y: placed.rect.midY)
		.help(ReportWords.hint(for: node))
		.accessibilityLabel("\(ReportWords.node(node)), \(format.amount(node.value))")
		.accessibilityHint(ReportWords.hint(for: node))
		.accessibilityRemoveTraits(Self.answersAPress(node) ? [] : .isButton)
		.accessibilityIdentifier("sankey.node.\(Self.identifier(node.key))")
	}

	private static func middle(of ribbon: SankeyLayout.Ribbon) -> CGPoint {
		CGPoint(x: (ribbon.sourceX + ribbon.targetX) / 2, y: (ribbon.source.lowerBound + ribbon.source.upperBound + ribbon.target.lowerBound + ribbon.target.upperBound) / 4)
	}

	/// The ribbon a key moves to from a node: Right walks the ribbons leaving it,
	/// Left the ribbons coming in, and Up and Down move along the side already chosen.
	static func ribbon(after chosen: SankeyTarget?, from node: Int, key: KeyEquivalent, in ribbons: [Step]) -> Int? {
		let leaving = ribbons.filter { $0.from == node }.sorted { $0.leaves < $1.leaves }.map(\.flow)
		let coming = ribbons.filter { $0.to == node }.sorted { $0.arrives < $1.arrives }.map(\.flow)
		let current: Int? = if case .flow(let flow) = chosen { flow } else { nil }
		let side = current.map { coming.contains($0) } == true ? coming : leaving
		func step(_ list: [Int], by offset: Int) -> Int? {
			guard let current, let index = list.firstIndex(of: current) else { return list.first }
			return list[min(max(index + offset, 0), list.count - 1)]
		}
		switch key {
		case .rightArrow: return leaving.contains(current ?? -1) ? step(leaving, by: 1) : leaving.first
		case .leftArrow: return coming.contains(current ?? -1) ? step(coming, by: 1) : coming.first
		case .downArrow: return step(side.isEmpty ? coming : side, by: 1)
		case .upArrow: return step(side.isEmpty ? coming : side, by: -1)
		default: return nil
		}
	}

	/// Where a ribbon leaves and arrives, top to bottom, for the arrow keys.
	struct Step {
		let flow: Int
		let from: Int
		let to: Int
		let leaves: CGFloat
		let arrives: CGFloat

		init(flow: Int, from: Int, to: Int, leaves: CGFloat, arrives: CGFloat) {
			(self.flow, self.from, self.to, self.leaves, self.arrives) = (flow, from, to, leaves, arrives)
		}

		init(_ ribbon: SankeyLayout.Ribbon) {
			self.init(flow: ribbon.flow, from: ribbon.from, to: ribbon.to, leaves: ribbon.source.lowerBound, arrives: ribbon.target.lowerBound)
		}
	}

	private func spoken(_ ribbon: SankeyLayout.Ribbon) -> String {
		"\(ReportWords.node(report.nodes[ribbon.from])) → \(ReportWords.node(report.nodes[ribbon.to])), \(format.amount(report.flows[ribbon.flow].value))"
	}

	/// A handle in the middle of a ribbon, where its two curves are furthest from the nodes,
	/// for VoiceOver. The keyboard reaches ribbons with the arrows from a node, so Tab skips it.
	private func flowElement(_ ribbon: SankeyLayout.Ribbon) -> some View {
		let thickness = max(ribbon.source.upperBound - ribbon.source.lowerBound, 4)
		let from = report.nodes[ribbon.from], to = report.nodes[ribbon.to]
		let opens = report.drillNode(.flow(ribbon.flow))
		return Button {
			activate(.flow(ribbon.flow))
		} label: {
			Color.clear.frame(width: 12, height: thickness)
		}
		.buttonStyle(.plain)
		.focusable(false)
		.position(Self.middle(of: ribbon))
		.allowsHitTesting(false)
		.accessibilityLabel(spoken(ribbon))
		.accessibilityHint(opens.map(ReportWords.hint(for:)) ?? "")
		.accessibilityRemoveTraits(opens.map(Self.answersAPress) == true ? [] : .isButton)
		.accessibilityIdentifier("sankey.flow.\(Self.identifier(from.key)).\(Self.identifier(to.key))")
	}

	private func explanation(_ node: SankeyNode) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s1) {
			Text("Shortfall \(format.amount(node.value))").font(.text(.body, weight: .semibold))
			Text(ReportWords.shortfallCaption).foregroundStyle(.textSecondary)
		}
		.padding(Spacing.s3)
	}

	@ViewBuilder private func label(_ node: SankeyNode, _ placed: SankeyPlacedLabel) -> some View {
		let name = ReportWords.node(node)
		let value = format.amount(node.value)
		let single = node.column == 3
		let leading = placed.side == .leading
		Group {
			if placed.side == .above {
				VStack(spacing: 0) {
					Text(name).font(.text(.body, weight: .semibold)).lineLimit(1).truncationMode(.tail)
					Text(value).font(.figures(.caption)).foregroundStyle(.textSecondary).fixedSize()
				}
			} else if single {
				HStack(spacing: Spacing.s2) {
					Text(name).font(.text(.caption, weight: .medium)).lineLimit(1).truncationMode(.tail)
					Text(value).font(.figures(.caption)).foregroundStyle(.textSecondary).fixedSize()
				}
			} else {
				VStack(alignment: leading ? .trailing : .leading, spacing: 0) {
					Text(name).font(.text(.body, weight: .medium)).lineLimit(1).truncationMode(.tail)
					Text(value).font(.figures(.caption)).foregroundStyle(.textSecondary).fixedSize()
				}
			}
		}
		.frame(width: placed.frame.width, height: placed.frame.height, alignment: placed.side == .above ? .center : leading ? .trailing : .leading)
		.position(x: placed.frame.midX, y: placed.frame.midY)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	/// Spending groups take the chart series in order, and each category its
	/// group's. Total and its sources are the secondary blue and debt paydown is brown,
	/// so the groups skip sky and copper; savings keeps the good color.
	static let groupTokens: [ColorToken] = ChartPalette.series.filter { ![ColorToken.chartSeries2, .chartSeries3].contains($0) }

	static func tokens(for report: SankeyReport) -> [ColorToken] {
		var tokens: [ColorToken] = []
		var groups = 0
		for node in report.nodes {
			switch node.key.kind {
			case .incomeCategory, .income, .refundsAndWithdrawals, .unreviewedTransfersIn, .shortfall: tokens.append(.moneyIncomeFill)
			case .savings: tokens.append(.chartSavings)
			case .debtPaydown: tokens.append(.chartDebtPaydown)
			case .unallocated: tokens.append(.chartUnallocated)
			case .categoryGroup:
				tokens.append(groupTokens[groups % groupTokens.count])
				groups += 1
			default: tokens.append(.chartExpense)
			}
		}
		for flow in report.flows where report.nodes[Int(flow.to)].key.kind == .category && report.nodes[Int(flow.from)].key.kind == .categoryGroup {
			tokens[Int(flow.to)] = tokens[Int(flow.from)]
		}
		return tokens
	}

	static func identifier(_ key: SankeyNodeKey) -> String {
		"\(key.kind)" + (key.id.map { ".\($0)" } ?? "")
	}
}

/// Label text measured in the faces the labels are drawn in.
enum SankeyLabelFonts {
	static let measure: SankeyLabelMeasure = { text, font in
		let face: NSFont = switch font {
		case .name: .systemFont(ofSize: 13, weight: .medium)
		case .nameStrong: .systemFont(ofSize: 13, weight: .semibold)
		case .nameSmall: .systemFont(ofSize: 11, weight: .medium)
		case .amount:
			NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium).fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11) } ?? .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
		}
		return ceil((text as NSString).size(withAttributes: [.font: face]).width) + 2
	}
}
