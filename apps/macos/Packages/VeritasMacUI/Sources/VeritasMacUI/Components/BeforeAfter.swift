import SwiftUI
import VeritasDesign

/// A figure as it was, quiet beside the one that takes its place.
struct BeforeFigure: View {
	let text: String
	let font: Font

	init(_ text: String, font: Font = .figures(.body)) {
		self.text = text
		self.font = font
	}

	var body: some View {
		Text(text)
			.font(font)
			.foregroundStyle(.textSecondary)
			.fixedSize()
	}
}

struct AfterFigure: View {
	let text: String
	let font: Font

	init(_ text: String, font: Font = .figures(.body, weight: .semibold)) {
		self.text = text
		self.font = font
	}

	var body: some View {
		Text(text)
			.font(font)
			.fixedSize()
	}
}

struct ChangeArrow: View {
	var body: some View {
		Image(systemName: "arrow.right")
			.imageScale(.small)
			.foregroundStyle(.textTertiary)
			.accessibilityHidden(true)
	}
}

/// What something was, then what it becomes. When they are the same it shows once.
struct BeforeAfter: View {
	let before: String?
	let after: String
	let isDate: Bool

	init(_ only: String, isDate: Bool = false) { self.init(only, only, isDate: isDate) }

	init(_ before: String, _ after: String, isDate: Bool = false) {
		self.before = before == after ? nil : before
		self.after = after
		self.isDate = isDate
	}

	private func font(_ weight: Font.Weight) -> Font { isDate ? .text(.body, weight: weight) : .figures(.body, weight: weight) }

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.s2) {
			if let before {
				BeforeFigure(before, font: font(isDate ? .regular : .medium))
				ChangeArrow()
				AfterFigure(after, font: font(.semibold))
			} else {
				Text(after)
					.font(font(isDate ? .regular : .medium))
					.fixedSize()
			}
		}
	}
}
