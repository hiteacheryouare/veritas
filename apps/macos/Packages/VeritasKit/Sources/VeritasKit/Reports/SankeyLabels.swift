import CoreGraphics
import Foundation
import VeritasCore

public struct SankeyLabelRequest: Sendable, Equatable {
	public enum Side: Sendable {
		case leading
		case trailing
		case above
	}

	public let node: Int
	public let side: Side
	/// The node's edge the label hangs from; for `above`, the node's middle.
	public let anchorX: CGFloat
	public let centerY: CGFloat
	public let size: CGSize
	public let maxWidth: CGFloat
	/// The least room the label is worth drawing in: its amount in full.
	public let minWidth: CGFloat
	public let priority: Double

	public init(node: Int, side: Side, anchorX: CGFloat, centerY: CGFloat, size: CGSize, maxWidth: CGFloat, minWidth: CGFloat = 0, priority: Double) {
		self.node = node
		self.side = side
		self.anchorX = anchorX
		self.centerY = centerY
		self.size = size
		self.maxWidth = maxWidth
		self.minWidth = minWidth
		self.priority = priority
	}
}

public struct SankeyPlacedLabel: Sendable, Equatable {
	public let node: Int
	public let side: SankeyLabelRequest.Side
	public let frame: CGRect
	public let isTruncated: Bool
}

/// Keeps a Sankey's labels apart: the largest nodes are labelled first, each
/// label slides along its column to clear its neighbours, and a label that
/// can't be given room near its node is dropped (hovering the node still
/// names it).
public enum SankeyLabelPlacer {
	public static let gap: CGFloat = 8
	public static let spacing: CGFloat = 2
	static let narrowest: CGFloat = 44

	public static func place(
		_ requests: [SankeyLabelRequest], vertical: ClosedRange<CGFloat>, maxShift: CGFloat, limitPerColumn: Int = .max
	) -> [SankeyPlacedLabel] {
		var placed: [SankeyPlacedLabel] = requests.filter { $0.side == .above }.map { request in
			SankeyPlacedLabel(
				node: request.node, side: .above,
				frame: CGRect(x: request.anchorX - request.size.width / 2, y: request.centerY - request.size.height / 2, width: request.size.width, height: request.size.height),
				isTruncated: false
			)
		}
		let sides = requests.filter { $0.side != .above && $0.maxWidth >= max(narrowest, $0.minWidth) }
		for column in Dictionary(grouping: sides, by: { "\($0.side)\($0.anchorX)" }).values {
			var kept: [(request: SankeyLabelRequest, top: CGFloat)] = []
			for candidate in column.sorted(by: { ($0.priority, $1.node) > ($1.priority, $0.node) }) {
				guard kept.count < limitPerColumn else { break }
				let trial = (kept.map(\.request) + [candidate]).sorted { $0.centerY < $1.centerY }
				guard let tops = spread(trial, vertical: vertical, maxShift: maxShift) else { continue }
				kept = zip(trial, tops).map { ($0, $1) }
			}
			placed += kept.map { request, top in
				let width = min(request.size.width, request.maxWidth)
				let x = request.side == .leading ? request.anchorX - gap - width : request.anchorX + gap
				return SankeyPlacedLabel(
					node: request.node, side: request.side,
					frame: CGRect(x: x, y: top, width: width, height: request.size.height),
					isTruncated: request.size.width > request.maxWidth
				)
			}
		}
		return placed.sorted { $0.node < $1.node }
	}

	public static func node(at point: CGPoint, in labels: [SankeyPlacedLabel]) -> Int? {
		labels.first { $0.frame.contains(point) }?.node
	}

	/// Tops for labels sorted by their wanted middle, the least total movement
	/// that keeps each one clear of the next (pool-adjacent-violators on the
	/// tops minus the stack above them), kept between the edges. `nil` when
	/// they can't all fit, or when one would end up further than `maxShift`
	/// from its node.
	private static func spread(_ labels: [SankeyLabelRequest], vertical: ClosedRange<CGFloat>, maxShift: CGFloat) -> [CGFloat]? {
		var offsets: [CGFloat] = []
		var stacked: CGFloat = 0
		for label in labels {
			offsets.append(stacked)
			stacked += label.size.height + spacing
		}
		let total = stacked - spacing
		guard total <= vertical.upperBound - vertical.lowerBound + 0.01 else { return nil }
		var blocks: [(sum: CGFloat, count: Int)] = []
		for (label, offset) in zip(labels, offsets) {
			blocks.append((label.centerY - label.size.height / 2 - offset, 1))
			while blocks.count > 1, let last = blocks.last, let before = blocks.dropLast().last,
				before.sum / CGFloat(before.count) > last.sum / CGFloat(last.count) {
				blocks.removeLast(2)
				blocks.append((before.sum + last.sum, before.count + last.count))
			}
		}
		let lowest = vertical.lowerBound, highest = vertical.upperBound - total
		let base = blocks.flatMap { block in Array(repeating: min(max(block.sum / CGFloat(block.count), lowest), highest), count: block.count) }
		let tops = zip(base, offsets).map { $0 + $1 }
		for (label, top) in zip(labels, tops) where abs(top + label.size.height / 2 - label.centerY) > maxShift {
			return nil
		}
		return tops
	}
}

extension SankeyPlacedLabel {
	public static func anyOverlap(_ labels: [SankeyPlacedLabel]) -> Bool {
		for (index, label) in labels.enumerated() {
			for other in labels[(index + 1)...] where label.frame.intersects(other.frame) { return true }
		}
		return false
	}
}

extension SankeyLayout {
	static let labelLineHeight: CGFloat = 15
	static let labelTwoLineHeight: CGFloat = 32

	/// The report's labels placed on this layout. Columns 0 to 2 carry a name over
	/// an amount, the categories one line, and Income's sits above its node.
	public func labels(report: SankeyReport, size: CGSize, format: MoneyFormat, measure: SankeyLabelMeasure = SankeyLabelWidth.estimate) -> [SankeyPlacedLabel] {
		let columnLeft = Dictionary(grouping: nodes.map { (column: Int(report.nodes[$0.index].column), rect: $0.rect) }, by: \.column).mapValues { $0.map(\.rect.minX).min() ?? 0 }
		let margin: CGFloat = 4
		let requests = nodes.map { placed -> SankeyLabelRequest in
			let node = report.nodes[placed.index]
			let column = Int(node.column)
			let single = column == 3
			let name = ReportWords.node(node)
			let amount = measure(format.amount(node.value), .amount)
			let nameWidth = measure(name, single ? .nameSmall : placed.labelSide == .above ? .nameStrong : .name)
			let width = single ? nameWidth + 8 + amount : max(nameWidth, amount)
			let room: CGFloat
			switch placed.labelSide {
			case .leading:
				let previous = columnLeft[column - 1].map { $0 + Self.nodeWidth + margin } ?? margin
				room = placed.rect.minX - SankeyLabelPlacer.gap - previous
			case .trailing:
				let next = columnLeft[column + 1].map { $0 - margin } ?? size.width - margin
				room = next - (placed.rect.maxX + SankeyLabelPlacer.gap)
			case .above:
				room = max(200, width)
			}
			return SankeyLabelRequest(
				node: placed.index, side: placed.labelSide.requestSide,
				anchorX: placed.labelSide == .leading ? placed.rect.minX : placed.labelSide == .trailing ? placed.rect.maxX : placed.rect.midX,
				centerY: placed.labelSide == .above ? placed.rect.minY - 16 : placed.rect.midY,
				size: CGSize(width: placed.labelSide == .above ? min(width, room) : width, height: placed.labelSide == .above ? Self.labelTwoLineHeight : single ? Self.labelLineHeight : Self.labelTwoLineHeight),
				maxWidth: room, minWidth: single ? amount + 8 + 30 : amount, priority: Double(node.value)
			)
		}
		return SankeyLabelPlacer.place(requests, vertical: Self.top...(size.height - 2), maxShift: Self.labelTwoLineHeight * 2.5)
	}
}

extension SankeyLayout.LabelSide {
	var requestSide: SankeyLabelRequest.Side {
		switch self {
		case .leading: .leading
		case .trailing: .trailing
		case .above: .above
		}
	}
}

extension SankeyCardLayout {
	public static let labelHeight: CGFloat = 14

	/// The card's insets: the first column's labels sit left of its nodes and the last
	/// column's right of them, so both edges need room that scales with the card.
	public static func insets(width: CGFloat) -> CGFloat {
		min(max(width * 0.26, 64), 130)
	}

	/// The top labels that fit, each to the right of its node except the first
	/// column's, which sit left of it, outside the ribbons.
	public func labels(
		nodes cardNodes: [SankeyCardNode], showPercentages: Bool, size: CGSize,
		measure: SankeyLabelMeasure = SankeyLabelWidth.estimate
	) -> [SankeyPlacedLabel] {
		let margin: CGFloat = 4
		let columnLeft = Dictionary(grouping: nodes, by: \.column).mapValues { $0.map(\.rect.minX).min() ?? 0 }
		let requests = nodes.compactMap { placed -> SankeyLabelRequest? in
			guard let words = CardWords.sankey(cardNodes[placed.index].label) else { return nil }
			let percentage = showPercentages ? cardNodes[placed.index].percentage : ""
			let percentageWidth = percentage.isEmpty ? 0 : 4 + measure(percentage, .amount)
			let width = measure(words, .nameSmall) + percentageWidth
			let isFirst = placed.column == 0 && columns > 1
			let side: SankeyLabelRequest.Side = isFirst ? .leading : .trailing
			let room: CGFloat
			if isFirst {
				room = placed.rect.minX - SankeyLabelPlacer.gap + 2 - margin
			} else if let next = columnLeft[placed.column + 1] {
				room = next - margin - (placed.rect.maxX + SankeyLabelPlacer.gap - 2)
			} else {
				room = size.width - margin - (placed.rect.maxX + SankeyLabelPlacer.gap - 2)
			}
			return SankeyLabelRequest(
				node: placed.index, side: side, anchorX: isFirst ? placed.rect.minX + 2 : placed.rect.maxX - 2,
				centerY: placed.rect.midY, size: CGSize(width: width, height: Self.labelHeight),
				maxWidth: room, minWidth: percentageWidth + 24, priority: Double(cardNodes[placed.index].value)
			)
		}
		let tall = max(Int(size.height / 44), 3)
		return SankeyLabelPlacer.place(
			requests, vertical: 0...size.height, maxShift: Self.labelHeight * 2, limitPerColumn: size.height < 260 ? tall : .max
		)
	}
}

public enum SankeyLabelFont: Sendable {
	/// 13 pt medium, 13 pt semibold, 11 pt medium, and 11 pt rounded tabular figures.
	case name
	case nameStrong
	case nameSmall
	case amount
}

public typealias SankeyLabelMeasure = @Sendable (String, SankeyLabelFont) -> CGFloat

public enum SankeyLabelWidth {
	/// A proportional face's average advance, a little generous, for callers with no font to measure.
	public static func estimate(_ text: String, _ font: SankeyLabelFont) -> CGFloat {
		let size: CGFloat = font == .name ? 13 : 11
		return CGFloat(text.count) * size * 0.55
	}
}
