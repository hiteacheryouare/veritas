import AppKit
import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Where the income went (R-REP-6, ST-8, design/mockups/sankey.html). Each
/// node opens its transactions; Shortfall explains itself instead.
struct SankeyScreen: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: SankeyModel
	@State private var drilldown: DrilldownModel?
	@State private var isChoosingRange = false
	@FocusState private var hasKeyFocus: Bool

	init(workspace: WorkspaceModel, model: SankeyModel? = nil) {
		self.workspace = workspace
		_model = State(initialValue: model ?? SankeyModel(workspace: workspace))
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: Spacing.s3) {
				if let report = model.report, !report.nodes.isEmpty {
					SankeyCanvas(report: report, format: model.format) { node in
						drilldown = model.drilldown(node)
					}
					.frame(height: 600)
					.padding(.vertical, Spacing.s2)
					.padding(.horizontal, Spacing.s4)
					.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
					.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
				}
			}
			.padding(.top, Spacing.s2)
			.padding(.horizontal, Spacing.s5)
			.padding(.bottom, Spacing.s6)
		}
		.overlay {
			if let report = model.report {
				if report.nodes.isEmpty {
					ScreenState(kind: .empty(title: "No income or spending in \(model.title)"))
				}
			} else {
				ScreenState(kind: .loading)
			}
		}
		.background(.surfaceWindow)
		.focusable()
		.focusEffectDisabled()
		.focused($hasKeyFocus)
		.restoresKeyFocus($hasKeyFocus)
		.defaultFocus($hasKeyFocus, true)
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
				.popover(isPresented: $isChoosingRange, arrowEdge: .bottom) {
					MonthRangePicker(period: model.period, thisMonth: model.thisMonth) { first, last in
						Task { await model.setCustom(first: first, last: last) }
					}
				}
			}
			ToolbarItem(placement: .primaryAction) { ReportPinButton(workspace: workspace, report: .sankey) }
		}
		.sheet(item: $drilldown) { DrilldownSheet(model: $0) }
		.task(id: workspace.changeCount) { await model.load() }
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
	@FocusState private var focused: Int?

	/// The pointer wins; without it, the node with keyboard focus is lit.
	private var shown: SankeyTarget? { hovered ?? focused.map(SankeyTarget.node) }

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
						let shape = Path(roundedRect: node.rect, cornerRadius: 3)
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
					nodeElement(report.nodes[placed.index], placed)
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
						.popover(isPresented: Binding(get: { self.explaining != nil }, set: { if !$0 { self.explaining = nil } })) { explanation(report.nodes[explaining]) }
						.allowsHitTesting(false)
				}
			}
			.contentShape(.rect)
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
		.accessibilityLabel("Where the income went")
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

	private func focusAnchor(_ layout: SankeyLayout) -> CGPoint {
		guard let focused, let node = layout.nodes.first(where: { $0.index == focused }) else { return .zero }
		return CGPoint(x: node.rect.midX, y: node.rect.minY)
	}

	/// The node's button: Tab reaches it with keyboard navigation on, and
	/// Space or a click opens it. Hover stays with the canvas underneath.
	private func nodeElement(_ node: SankeyNode, _ placed: SankeyLayout.Node) -> some View {
		let height = max(placed.rect.height, 12)
		return Button {
			activate(.node(placed.index))
		} label: {
			Color.clear
				.frame(width: placed.rect.width + 10, height: height)
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.focused($focused, equals: placed.index)
		.position(x: placed.rect.midX, y: placed.rect.midY)
		.help(ReportWords.drillAction(for: node) ?? ReportWords.shortfallCaption)
		.accessibilityLabel("\(ReportWords.node(node)), \(format.amount(node.value))")
		.accessibilityHint(ReportWords.drillAction(for: node) ?? ReportWords.shortfallCaption)
		.accessibilityIdentifier("sankey.node.\(Self.identifier(node.key))")
	}

	/// A handle in the middle of a ribbon, where its two curves are furthest from the nodes.
	private func flowElement(_ ribbon: SankeyLayout.Ribbon) -> some View {
		let thickness = max(ribbon.source.upperBound - ribbon.source.lowerBound, 4)
		let middle = CGPoint(x: (ribbon.sourceX + ribbon.targetX) / 2, y: (ribbon.source.lowerBound + ribbon.source.upperBound + ribbon.target.lowerBound + ribbon.target.upperBound) / 4)
		let from = report.nodes[ribbon.from], to = report.nodes[ribbon.to]
		return Color.clear
			.frame(width: 12, height: thickness)
			.position(middle)
			.allowsHitTesting(false)
			.accessibilityElement()
			.accessibilityAddTraits(.isButton)
			.accessibilityLabel("\(ReportWords.node(from)) → \(ReportWords.node(to)), \(format.amount(report.flows[ribbon.flow].value))")
			.accessibilityAction { activate(.flow(ribbon.flow)) }
			.accessibilityIdentifier("sankey.flow.\(Self.identifier(from.key)).\(Self.identifier(to.key))")
	}

	private func explanation(_ node: SankeyNode) -> some View {
		VStack(alignment: .leading, spacing: 4) {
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
					Text(value).font(.figures(.caption)).foregroundStyle(.textSecondary).lineLimit(1)
				}
			} else if single {
				HStack(spacing: 6) {
					Text(name).font(.text(.caption, weight: .medium)).lineLimit(1).truncationMode(.tail)
					Text(value).font(.figures(.caption)).foregroundStyle(.textSecondary).fixedSize()
				}
			} else {
				VStack(alignment: leading ? .trailing : .leading, spacing: 0) {
					Text(name).font(.text(.body, weight: .medium)).lineLimit(1).truncationMode(.tail)
					Text(value).font(.figures(.caption)).foregroundStyle(.textSecondary).lineLimit(1)
				}
			}
		}
		.frame(width: placed.frame.width, height: placed.frame.height, alignment: placed.side == .above ? .center : leading ? .trailing : .leading)
		.position(x: placed.frame.midX, y: placed.frame.midY)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	/// Spending groups take the category palette in order, and each category its
	/// group's. Income and its sources are cerulean and debt paydown is brown, so the
	/// groups skip cerulean, copper and moss; savings keeps the good color.
	static let groupTokens: [ColorToken] = ColorToken.categories.filter { ![ColorToken.category2, .category4, .category9].contains($0) }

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
		case .nameSmall: .systemFont(ofSize: 11, weight: .medium)
		case .amount:
			NSFont.systemFont(ofSize: 11, weight: .medium).fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11) } ?? .systemFont(ofSize: 11, weight: .medium)
		}
		return ceil((text as NSString).size(withAttributes: [.font: face]).width) + 2
	}
}
