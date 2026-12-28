import SwiftUI
import VeritasDesign

/// Rows of different kinds in one group, with a divider between them.
struct Divided<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		Group(subviews: content) { rows in
			ForEach(rows) { row in
				if row.id != rows.first?.id { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
				row
			}
		}
	}
}
