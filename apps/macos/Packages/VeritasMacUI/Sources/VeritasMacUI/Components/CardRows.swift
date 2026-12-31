import SwiftUI
import VeritasDesign

/// Cards in rows of `columns`, each as tall as the tallest in its row. A card fills the height it is given.
struct CardRows<Item, Card: View>: View {
	let items: [Item]
	let itemID: KeyPath<Item, String>
	let columns: Int
	@ViewBuilder let card: (Item) -> Card

	private struct Row: Identifiable {
		let id: String
		let items: [Item]
	}

	private var rows: [Row] {
		stride(from: 0, to: items.count, by: columns).map { start in
			Row(id: items[start][keyPath: itemID], items: Array(items[start..<min(start + columns, items.count)]))
		}
	}

	var body: some View {
		Grid(alignment: .topLeading, horizontalSpacing: Spacing.s4, verticalSpacing: Spacing.s4) {
			ForEach(rows) { row in
				GridRow {
					ForEach(row.items, id: itemID) { item in
						card(item)
					}
					ForEach(row.items.count..<columns, id: \.self) { _ in
						Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
					}
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}
