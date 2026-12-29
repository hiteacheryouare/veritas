import SwiftUI
import VeritasDesign

struct GroupedRows<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		VStack(spacing: 0) {
			content
		}
		.cardSurface()
	}
}

struct LabeledRow<Control: View>: View {
	let title: String
	@ViewBuilder let control: Control

	init(_ title: String, @ViewBuilder control: () -> Control) {
		self.title = title
		self.control = control()
	}

	var body: some View {
		HStack {
			Text(title)
				.fixedSize(horizontal: false, vertical: true)
				.layoutPriority(1)
			Spacer(minLength: Spacing.s4)
			control.environment(\.amountFieldLabel, title)
		}
		.font(.text(.body))
		.padding(.horizontal, Spacing.s4)
		.frame(minHeight: Size.row)
	}
}
