import CoreGraphics
import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

struct SankeyLabelTests {
	private let none = ReportLabels(hidden: false, archived: false, deleted: false, closedGoal: false, needsReview: false)

	/// Two paychecks into Income, eight groups of up to twelve categories each,
	/// most of them a few dollars: far more nodes than a column has room to label.
	private var crowdedReport: SankeyReport {
		func node(_ kind: SankeyNodeKind, _ id: String?, _ name: String, _ value: Int64, _ column: UInt8) -> SankeyNode {
			SankeyNode(key: SankeyNodeKey(kind: kind, id: id), name: name, value: value, labels: none, count: 3, column: column)
		}
		var nodes = [node(.incomeCategory, "pay", "Paycheck", 400_000, 0), node(.incomeCategory, "side", "Side work from the weekend market stall", 20_000, 0), node(.income, nil, "", 420_000, 1)]
		var flows = [SankeyFlow(from: 0, to: 2, value: 400_000), SankeyFlow(from: 1, to: 2, value: 20_000)]
		for group in 0..<8 {
			var members: [Int64] = []
			for offset in 0..<(group + 5) {
				let big: Int64 = 20_000 / Int64(offset + 1)
				members.append(big + 100 * Int64(offset % 4))
			}
			let groupIndex = UInt32(nodes.count)
			nodes.append(node(.categoryGroup, "g\(group)", "Group number \(group) with a long name", members.reduce(0, +), 2))
			flows.append(SankeyFlow(from: 2, to: groupIndex, value: members.reduce(0, +)))
			for (offset, value) in members.enumerated() {
				flows.append(SankeyFlow(from: groupIndex, to: UInt32(nodes.count), value: value))
				nodes.append(node(.category, "g\(group)c\(offset)", "Category \(group).\(offset) and its long explanatory name", value, 3))
			}
		}
		return SankeyReport(first: "2026-10-01", last: "2026-10-31", nodes: nodes, flows: flows)
	}

	@Test(arguments: [CGSize(width: 960, height: 600), CGSize(width: 640, height: 420), CGSize(width: 420, height: 300)])
	func noTwoFullSizeLabelsIntersectAndAllStayOnTheCanvas(size: CGSize) {
		let report = crowdedReport
		let layout = SankeyLayout(report: report, size: size)
		let labels = layout.labels(report: report, size: size, format: MoneyFormat())
		#expect(!labels.isEmpty)
		#expect(!SankeyPlacedLabel.anyOverlap(labels))
		let canvas = CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -4)
		for label in labels where label.side != .above {
			#expect(canvas.contains(label.frame), "\(label.node) at \(label.frame) leaves \(size)")
		}
		#expect(labels.count < report.nodes.count, "the crowd can't all be labelled")
	}

	@Test func theBiggestNodesKeepTheirLabelsAndLongNamesTruncate() {
		let report = crowdedReport
		let layout = SankeyLayout(report: report, size: CGSize(width: 960, height: 600))
		let labels = layout.labels(report: report, size: CGSize(width: 960, height: 600), format: MoneyFormat())
		let shown = Set(labels.map(\.node))
		#expect(shown.contains(0) && shown.contains(2), "the paycheck and Income")
		let biggestCategory = report.nodes.indices.filter { report.nodes[$0].column == 3 }.max { report.nodes[$0].value < report.nodes[$1].value }!
		#expect(shown.contains(biggestCategory))
		#expect(labels.first { $0.node == 1 }?.isTruncated == true, "a long source name is cut to the room beside its node")
	}

	@Test func aSmallCardShowsOnlyItsTopLabelsOutsideTheRibbons() {
		let report = crowdedReport
		let nodes = report.nodes.map { SankeyCardNode(key: "\($0.key.id ?? "income")", label: .name(name: $0.name.isEmpty ? "Income" : $0.name), percentage: "12.5%", color: .gray, value: $0.value) }
		let links = report.flows.map { SankeyCardLink(source: $0.from, target: $0.to, value: $0.value, folded: [], color: nil) }
		for size in [CGSize(width: 300, height: 200), CGSize(width: 520, height: 360), CGSize(width: 900, height: 700)] {
			let inset = SankeyCardLayout.insets(width: size.width)
			let layout = SankeyCardLayout(nodes: nodes, links: links, size: size, leadingInset: inset, trailingInset: inset)
			let labels = layout.labels(nodes: nodes, showPercentages: true, size: size)
			#expect(!labels.isEmpty)
			#expect(!SankeyPlacedLabel.anyOverlap(labels), "\(size)")
			#expect(labels.allSatisfy { CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -1).contains($0.frame) }, "\(size)")
			let last = layout.columns - 1
			for label in labels {
				let placed = layout.nodes.first { $0.index == label.node }!
				if placed.column == 0 { #expect(label.frame.maxX <= placed.rect.minX, "the first column's labels sit left of their nodes") }
				if placed.column == last { #expect(label.frame.minX >= placed.rect.maxX, "the last column's labels sit right of their nodes") }
			}
			if size.height < 260 {
				#expect(labels.count <= 4 * layout.columns, "a small card labels only its top few per column")
			}
		}
	}

	@Test func savingsDebtPaydownAndUnallocatedAreLabelledOnTheirRight() throws {
		func node(_ kind: SankeyNodeKind, _ name: String, _ value: Int64, _ column: UInt8) -> SankeyNode {
			SankeyNode(key: SankeyNodeKey(kind: kind, id: name), name: name, value: value, labels: none, count: 1, column: column)
		}
		let nodes = [node(.incomeCategory, "Pay", 1000, 0), node(.income, "", 1000, 1), node(.categoryGroup, "Housing", 500, 2), node(.savings, "Savings", 200, 2), node(.debtPaydown, "Debt", 200, 2), node(.unallocated, "Left", 100, 2), node(.category, "Rent", 500, 3)]
		let flows: [(UInt32, UInt32, Int64)] = [(0, 1, 1000), (1, 2, 500), (1, 3, 200), (1, 4, 200), (1, 5, 100), (2, 6, 500)]
		let report = SankeyReport(first: "2026-10-01", last: "2026-10-31", nodes: nodes, flows: flows.map { SankeyFlow(from: $0.0, to: $0.1, value: $0.2) })
		let size = CGSize(width: 960, height: 600)
		let layout = SankeyLayout(report: report, size: size)
		let labels = layout.labels(report: report, size: size, format: MoneyFormat())
		for index in [3, 4, 5] {
			let label = try #require(labels.first { $0.node == index })
			#expect(label.side == .trailing)
			#expect(label.frame.minX >= layout.nodes[index].rect.maxX)
		}
		let group = try #require(labels.first { $0.node == 2 })
		#expect(group.side == .leading && group.frame.maxX <= layout.nodes[2].rect.minX)
		#expect(!SankeyPlacedLabel.anyOverlap(labels))
	}

	@Test func aLabelNeverGetsLessRoomThanItsAmount() {
		let request = SankeyLabelRequest(node: 0, side: .trailing, anchorX: 50, centerY: 100, size: CGSize(width: 120, height: 32), maxWidth: 70, minWidth: 90, priority: 1)
		#expect(SankeyLabelPlacer.place([request], vertical: 0...300, maxShift: 20).isEmpty)
	}

	@Test func hoveringALabelNamesItsNode() {
		let label = SankeyPlacedLabel(node: 4, side: .trailing, frame: CGRect(x: 100, y: 10, width: 80, height: 14), isTruncated: true)
		#expect(SankeyLabelPlacer.node(at: CGPoint(x: 120, y: 15), in: [label]) == 4)
		#expect(SankeyLabelPlacer.node(at: CGPoint(x: 20, y: 15), in: [label]) == nil)
	}

	@Test func labelsNudgeApartAndTheLowestPriorityOnesDrop() {
		func request(_ node: Int, _ y: CGFloat, _ priority: Double) -> SankeyLabelRequest {
			SankeyLabelRequest(node: node, side: .trailing, anchorX: 50, centerY: y, size: CGSize(width: 60, height: 14), maxWidth: 100, priority: priority)
		}
		let labels = SankeyLabelPlacer.place([request(0, 100, 5), request(1, 101, 9), request(2, 102, 1)], vertical: 0...300, maxShift: 20)
		#expect(labels.count == 3 && !SankeyPlacedLabel.anyOverlap(labels))
		let tight = SankeyLabelPlacer.place([request(0, 100, 5), request(1, 101, 9), request(2, 102, 1)], vertical: 0...300, maxShift: 14)
		#expect(Set(tight.map(\.node)) == [0, 1], "the third would sit more than 14 points from its node")
	}
}
