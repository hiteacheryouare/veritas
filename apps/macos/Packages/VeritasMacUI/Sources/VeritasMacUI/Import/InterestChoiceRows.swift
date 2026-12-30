import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// "Is this the interest?" under a bank's line, or what we already know about it.
struct InterestChoiceRows: View {
	let row: ImportPreviewRow
	let title: String
	let words: InterestWords
	/// The entry it's the interest of, while it waits.
	let waiting: InterestEntry?
	let chosen: ImportRowAction?
	let choose: (ImportRowAction) -> Void
	let identifier: String

	private var caption: String? {
		if row.status == .interestInPayments { return InterestWords.inPayments }
		guard let interest = row.interest else { return nil }
		switch interest.figure {
		case .missing: return waiting.map(words.isWaiting) ?? interest.estimate.map { words.comesTo(interest, $0) } ?? words.name(interest)
		case .banks: return interest.unpaidId == nil ? InterestWords.alreadyFromBank(interest.end) : words.name(interest)
		case .estimate, .own, .locked: return row.asksAboutInterest ? words.name(interest) : nil
		}
	}

	var body: some View {
		if caption != nil || row.asksAboutInterest {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				if let caption {
					Text(caption)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				if row.asksAboutInterest {
					Picker("\(InterestWords.isThisTheInterest) \(title)", selection: Binding(get: { chosen }, set: { if let action = $0 { choose(action) } })) {
						ForEach(row.interestChoices, id: \.self) { Text(label($0)).tag(ImportRowAction?.some($0)) }
					}
					.segmentedChoice()
					.accessibilityIdentifier(identifier)
				}
			}
		}
	}

	private func label(_ action: ImportRowAction) -> String {
		guard let interest = row.interest else { return "" }
		switch action {
		case .asInterest: return interest.figure == .missing ? words.addAs(interest) : words.use(row.amount)
		case .attach: return words.keep(interest.existing?.amount ?? row.amount)
		case .add: return interest.figure == .missing ? ImportWords.addAsNew : InterestWords.addBoth
		case .skip: return ImportWords.leaveOut
		}
	}
}
