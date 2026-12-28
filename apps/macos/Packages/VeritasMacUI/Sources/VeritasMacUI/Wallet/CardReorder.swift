import CoreGraphics

/// A card being dragged among the others of its kind. The cards keep their places in the grid
/// until the drop is saved, and only their drawing moves, so nothing jumps when the saved order arrives.
struct CardReorder: Equatable {
	/// The order the drag began with. Another order means the drop has landed.
	let ids: [String]
	let id: String
	var translation = CGSize.zero
	var isReleased = false

	/// Where a grid's cells are.
	struct Cells: Equatable {
		let columns: Int
		let size: CGSize
		let spacing: CGFloat

		func origin(_ index: Int) -> CGPoint {
			CGPoint(x: CGFloat(index % columns) * (size.width + spacing), y: CGFloat(index / columns) * (size.height + spacing))
		}

		/// The cell a card lands in, for one whose top leading corner is at `point`.
		func index(at point: CGPoint, count: Int) -> Int {
			let column = min(max(Int((point.x / (size.width + spacing)).rounded()), 0), columns - 1)
			let row = max(Int((point.y / (size.height + spacing)).rounded()), 0)
			return min(row * columns + column, count - 1)
		}
	}

	private var start: Int { ids.firstIndex(of: id) ?? 0 }

	func target(in cells: Cells) -> Int {
		let from = cells.origin(start)
		return cells.index(at: CGPoint(x: from.x + translation.width, y: from.y + translation.height), count: ids.count)
	}

	/// The place `other` stands in while the grid makes room.
	func place(of other: String, in cells: Cells) -> Int {
		let index = ids.firstIndex(of: other) ?? 0, target = target(in: cells)
		if other == id { return target }
		if index > start, index <= target { return index - 1 }
		if index < start, index >= target { return index + 1 }
		return index
	}

	/// How far from its own cell a card is drawn.
	func offset(of other: String, in cells: Cells) -> CGSize {
		if other == id, !isReleased { return translation }
		let from = cells.origin(ids.firstIndex(of: other) ?? 0), to = cells.origin(place(of: other, in: cells))
		return CGSize(width: to.x - from.x, height: to.y - from.y)
	}
}
