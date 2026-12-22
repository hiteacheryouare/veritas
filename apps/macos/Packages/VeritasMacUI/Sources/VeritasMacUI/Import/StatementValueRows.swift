import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The import review's "Value on {date}" field (VAL-10.1, CSV-4.12), editable
/// before anything is saved, with the lines that explain it.
struct StatementValueRows: View {
	@Bindable var field: StatementValueField

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			GroupedRows {
				LabeledRow("Date") {
					if let date = field.date {
						DatePicker("Date", selection: Binding(get: { date }, set: { field.date = $0 }), in: ...field.latestDate, displayedComponents: .date)
							.veritasDatePicker()
							.labelsHidden()
							.accessibilityIdentifier("import.value.date")
					} else {
						Button("Choose Date") { field.chooseDate() }
							.accessibilityIdentifier("import.value.chooseDate")
					}
				}
				Divider()
				LabeledRow(field.label) {
					AmountTextField(field: field.amount) { _ in }
						.frame(width: 140)
						.accessibilityIdentifier("import.value.amount")
				}
			}
			ForEach([field.belowZeroLine, field.summedLine, field.replacesLine, field.movedLine].compactMap { $0 }, id: \.self) { line in
				Text(line).foregroundStyle(.textSecondary)
			}
			.accessibilityIdentifier("import.value.lines")
			if field.date == nil {
				Text("The file has no date for its value, so choose the date it's for.")
					.font(.text(.caption))
					.foregroundStyle(.textSecondary)
			}
		}
		.fixedSize(horizontal: false, vertical: true)
	}
}
