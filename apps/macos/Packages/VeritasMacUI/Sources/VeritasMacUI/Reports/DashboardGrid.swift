import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What a card's menu and its figures ask of the page it's on.
struct CardActions {
	let open: (DashboardCard) -> Void
	let edit: (DashboardCard) -> Void
	let remove: (DashboardCard) -> Void
}

/// A dashboard page on its 12 columns. A page too narrow for them flows the same
/// cards two across, and leaves the saved places alone (design/layouts.md §17).
struct DashboardGrid: View {
	static let rowHeight: CGFloat = 100
	static let gap: CGFloat = Spacing.s3
	/// The narrowest page that keeps its 12 columns.
	static let narrowest: CGFloat = 864

	let sheet: DashboardSheet
	let model: DashboardModel
	let desk: CardDesk
	var isNarrow = false
	var openedID: String?
	var morphSpace: Namespace.ID?
	let actions: CardActions

	var body: some View {
		let drawn = isNarrow ? sheet.narrowed : sheet
		let saved = Dictionary(sheet.cards.map { ($0.id, $0) }) { first, _ in first }
		let rows = drawn.rows
		GeometryReader { proxy in
			let column = (proxy.size.width - Self.gap * 11) / 12
			ZStack(alignment: .topLeading) {
				ForEach(drawn.cards) { card in
					let row = rows[card.id] ?? card.y
					Group {
						if card.id == openedID {
							Color.clear
						} else {
							WidgetCard(card: saved[card.id] ?? card, drawnWidth: card.width, row: row, model: model, desk: desk, isNarrow: isNarrow, cell: CGSize(width: column + Self.gap, height: Self.rowHeight + Self.gap), actions: actions)
								.morph(card.id, in: morphSpace)
						}
					}
					.frame(width: span(card.width, column), height: Self.height(card.height))
					.id(card.id)
					.padding(.leading, CGFloat(card.x) * (column + Self.gap))
					.padding(.top, CGFloat(row) * (Self.rowHeight + Self.gap))
				}
			}
			.motion(.settle, value: drawn.cards.map { Slot(card: $0, row: rows[$0.id] ?? $0.y) })
		}
		.frame(height: Self.height(drawn.cards.map { (rows[$0.id] ?? $0.y) + $0.height }.max() ?? 0))
		.containerIdentifier("dashboard.grid")
	}

	/// Where a card sits, so the others settle into place when one moves or resizes.
	private struct Slot: Equatable {
		let id: String
		let x: Int64
		let row: Int64
		let width: Int64
		let height: Int64

		init(card: DashboardCard, row: Int64) {
			id = card.id
			x = card.x
			self.row = row
			width = card.width
			height = card.height
		}
	}

	private func span(_ columns: Int64, _ width: CGFloat) -> CGFloat {
		CGFloat(columns) * width + CGFloat(max(columns - 1, 0)) * Self.gap
	}

	static func height(_ rows: Int64) -> CGFloat {
		CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * gap
	}
}

/// A card's place on the grid: its column and its compacted row.
struct GridSlot: Equatable {
	let column: Int64
	let row: Int64
}

/// A dropped card holds its drop target until the model has moved it, so it
/// never bounces back to its old slot first. A move can return before the
/// card moves, when a newer reload overtakes the move's own load, so the hold
/// ends only when the card's slot changes, or when the move is over and no
/// load is left that could still move it.
struct DropHold: Equatable {
	let id = UUID()
	let origin: GridSlot
	var isReleased = false
	var isMoveFinished = false

	func isOver(slot: GridSlot, isLoading: Bool) -> Bool {
		guard isReleased else { return false }
		return slot != origin || (isMoveFinished && !isLoading)
	}

	/// What the card watches to end its hold.
	struct Check: Equatable {
		let slot: GridSlot
		let isLoading: Bool
		let hold: DropHold?
	}
}

private struct WidgetCard: View {
	/// The card as it's saved, which its menu, editor and moves work from.
	let card: DashboardCard
	/// How many columns it takes on this page, which a narrow page changes.
	let drawnWidth: Int64
	let row: Int64
	let model: DashboardModel
	let desk: CardDesk
	let isNarrow: Bool
	/// One grid step, gap included.
	let cell: CGSize
	let actions: CardActions
	/// The pointer's travel while dragging, then the snapped slot's offset until the core answers.
	@State private var drag: CGSize = .zero
	@State private var hold: DropHold?
	/// The size being dragged to, in columns and rows, drawn as an outline.
	@State private var growth: (columns: Int64, rows: Int64)?
	@State private var isHovering = false
	@FocusState private var isMenuFocused: Bool

	private var slot: GridSlot { GridSlot(column: card.x, row: row) }

	/// Once the core moves the card, the offset shrinks by the same amount, so the card never jumps.
	private var dragOffset: CGSize {
		guard let hold else { return drag }
		return CGSize(
			width: drag.width - CGFloat(slot.column - hold.origin.column) * cell.width,
			height: drag.height - CGFloat(slot.row - hold.origin.row) * cell.height
		)
	}

	private var opens: Bool { !model.isEditing && card.opensFullSize }
	private var canMove: Bool { model.canPlace && !isNarrow }
	private var showsTools: Bool { isHovering || isMenuFocused || model.isEditing }
	private var hasLanded: Bool { model.landed == card.id }

	private var face: DashboardCard {
		var drawn = card
		drawn.width = drawnWidth
		return drawn
	}

	var body: some View {
		DashboardCardFace(card: face, format: model.format, desk: model.isEditing ? nil : desk, openReport: opens ? { actions.open(card) } : nil) { tools }
			.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
			.overlay {
				RoundedRectangle(cornerRadius: Radius.section)
					.strokeBorder(outline.color, style: StrokeStyle(lineWidth: outline.width, dash: model.isEditing && !hasLanded ? [5, 3] : []))
			}
			.overlay { if model.isEditing, canMove { handles } }
			.overlay(alignment: .bottomTrailing) { if isHovering, canMove, !model.isEditing { corner } }
			.overlay(alignment: .topLeading) { growthOutline }
			.contentShape(.rect(cornerRadius: Radius.section))
			.onTapGesture { if opens { actions.open(card) } }
			.offset(dragOffset)
			.zIndex(hold == nil ? 0 : 1)
			.gesture(model.isEditing && canMove ? moveGesture(.local) : nil)
			.onHover { isHovering = $0 }
			.onChange(of: DropHold.Check(slot: slot, isLoading: model.isLoading, hold: hold)) { endHoldIfOver() }
			.accessibilityElement(children: .contain)
			// After the element is made, or VO-Shift-M can't open it.
			.contextMenu {
				if opens { Button("Open") { actions.open(card) } }
				menu
				Divider()
				PinMenuButton(model: model.workspace, pin: .report(.pinned(card: card)))
				if canMove { placement }
			}
			.accessibilityLabel(card.spoken(format: model.format))
			.accessibilityAction(named: "Open") { if opens { actions.open(card) } }
			.accessibilityIdentifier("widget.\(card.id)")
	}

	private var outline: (color: Color, width: CGFloat) {
		if hasLanded { return (.focusRing, 2) }
		return model.isEditing ? (.accent, 1.5) : (.edgeGrouped, 1)
	}

	private var tools: some View {
		HStack(spacing: 0) {
			if canMove {
				Image(systemName: "line.3.horizontal")
					.foregroundStyle(.textTertiary)
					.frame(width: Size.controlSmall, height: Size.controlSmall)
					.contentShape(.rect)
					.pointerStyle(.grabIdle)
					.gesture(moveGesture(.global))
					.help(ReportCardWords.dragToMove)
					.accessibilityHidden(true)
			}
			MoreMenu(ReportCardWords.moreAbout(card.title), identifier: "widget.\(card.id).more") {
				if opens {
					Button("Open") { actions.open(card) }
					Divider()
				}
				menu
				if model.isEditing, canMove { placement }
			}
			.focused($isMenuFocused)
		}
		.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.control))
		.opacity(showsTools ? 1 : 0)
		.motion(.instant, value: showsTools)
	}

	private func steps(_ translation: CGSize) -> (columns: Int64, rows: Int64) {
		(Int64((translation.width / cell.width).rounded()), Int64((translation.height / cell.height).rounded()))
	}

	/// The card follows the pointer, settles into the snapped slot on release,
	/// and holds it until the model has the card's new slot (`DropHold`).
	private func moveGesture(_ space: CoordinateSpace) -> some Gesture {
		DragGesture(minimumDistance: 4, coordinateSpace: space)
			.onChanged { value in
				if hold == nil { hold = DropHold(origin: slot) }
				drag = value.translation
			}
			.onEnded { value in
				let (columns, rows) = steps(value.translation)
				hold?.isReleased = true
				let dropped = hold?.id
				Motion.perform(.settle) {
					drag = CGSize(width: CGFloat(columns) * cell.width, height: CGFloat(rows) * cell.height)
				}
				Task {
					await model.move(card, columns: columns, rows: rows)
					if hold?.id == dropped { hold?.isMoveFinished = true }
				}
			}
	}

	private func endHoldIfOver() {
		guard let hold, hold.isOver(slot: slot, isLoading: model.isLoading) else { return }
		Motion.perform(.settle) {
			drag = .zero
			self.hold = nil
		}
	}

	private var corner: some View {
		CornerMark()
			.stroke(Color.textTertiary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
			.frame(width: 8, height: 8)
			.padding(Spacing.s2)
			.contentShape(.rect)
			.pointerStyle(.frameResize(position: .bottomTrailing))
			.gesture(
				DragGesture(minimumDistance: 2, coordinateSpace: .global)
					.onChanged { value in growth = steps(value.translation) }
					.onEnded { value in
						growth = nil
						let (columns, rows) = steps(value.translation)
						Task { await model.resize(card, columns: columns, rows: rows) }
					}
			)
			.help(ReportCardWords.dragToResize)
			.accessibilityHidden(true)
	}

	@ViewBuilder private var growthOutline: some View {
		if let growth {
			let minimum = card.minimumSize
			let width = min(max(card.width + growth.columns, minimum.width), DashboardSheet.columns - card.x)
			let height = max(card.height + growth.rows, minimum.height)
			RoundedRectangle(cornerRadius: Radius.section)
				.strokeBorder(Color.focusRing, lineWidth: 2)
				.frame(width: CGFloat(width) * cell.width - DashboardGrid.gap, height: DashboardGrid.height(height))
				.allowsHitTesting(false)
		}
	}

	/// Edges and corners: each drags its own sides, as Actual's grid does.
	private var handles: some View {
		GeometryReader { proxy in
			let size = proxy.size
			ForEach(Handle.allCases, id: \.self) { handle in
				handle.shape
					.fill(Color.accent)
					.frame(width: handle.isCorner ? 10 : (handle.isVertical ? 6 : 28), height: handle.isCorner ? 10 : (handle.isVertical ? 28 : 6))
					.padding(6)
					.contentShape(.rect)
					.position(handle.point(in: size))
					.gesture(DragGesture(minimumDistance: 2).onEnded { value in
						let (columns, rows) = steps(value.translation)
						Task {
							await model.resize(
								card,
								leading: handle.leading ? columns : 0, top: handle.top ? rows : 0,
								trailing: handle.trailing ? columns : 0, bottom: handle.bottom ? rows : 0
							)
						}
					})
					.accessibilityHidden(true)
			}
		}
	}

	/// ⋯ on a card. One Veritas made from an Actual report has its settings in Actual's report.
	@ViewBuilder private var menu: some View {
		if model.canEdit, card.kind != nil {
			if !card.upgraded {
				Button(ReportCardWords.edit) { actions.edit(card) }
					.accessibilityIdentifier("widget.edit")
				Button(ReportCardWords.duplicate) { Task { await model.duplicate(card) } }
					.accessibilityIdentifier("widget.duplicate")
			}
			if !model.otherPages.isEmpty {
				Menu(ReportCardWords.moveToPage) {
					ForEach(model.otherPages) { page in
						Button(page.name) { Task { await model.move(card, toPage: page.id) } }
					}
				}
			}
		}
		if card.upgraded, !model.isReadOnly {
			Button("Show the Imported Report Again") { Task { await model.revertUpgrade(card) } }
		}
		if model.canEdit {
			Divider()
			Button(ReportCardWords.remove, role: .destructive) { actions.remove(card) }
				.accessibilityIdentifier("widget.remove")
		}
	}

	@ViewBuilder private var placement: some View {
		Menu("Move") {
			Button("Left") { Task { await model.move(card, columns: -1) } }
			Button("Right") { Task { await model.move(card, columns: 1) } }
			Button("Up") { Task { await model.move(card, down: false) } }
				.disabled(model.sheet?.placementUp(card) == nil)
			Button("Down") { Task { await model.move(card, down: true) } }
				.disabled(model.sheet?.placementDown(card) == nil)
		}
		Menu("Resize") {
			Button("Wider") { Task { await model.resize(card, columns: 1) } }
			Button("Narrower") { Task { await model.resize(card, columns: -1) } }
			Button("Taller") { Task { await model.resize(card, rows: 1) } }
			Button("Shorter") { Task { await model.resize(card, rows: -1) } }
		}
	}
}

/// The two short strokes in a card's resize corner.
private struct CornerMark: Shape {
	func path(in rect: CGRect) -> Path {
		Path { path in
			path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
			path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
			path.move(to: CGPoint(x: rect.maxX, y: rect.midY))
			path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
		}
	}
}

private enum Handle: CaseIterable {
	case top, bottom, leftEdge, rightEdge, topLeft, topRight, bottomLeft, bottomRight

	var leading: Bool { self == .leftEdge || self == .topLeft || self == .bottomLeft }
	var trailing: Bool { self == .rightEdge || self == .topRight || self == .bottomRight }
	var top: Bool { self == .top || self == .topLeft || self == .topRight }
	var bottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
	var isCorner: Bool { (leading || trailing) && (top || bottom) }
	var isVertical: Bool { self == .leftEdge || self == .rightEdge }

	var shape: AnyShape {
		isCorner ? AnyShape(Circle()) : AnyShape(Capsule())
	}

	func point(in size: CGSize) -> CGPoint {
		let x: CGFloat = leading ? 0 : (trailing ? size.width : size.width / 2)
		let y: CGFloat = top ? 0 : (bottom ? size.height : size.height / 2)
		return CGPoint(x: x, y: y)
	}
}
