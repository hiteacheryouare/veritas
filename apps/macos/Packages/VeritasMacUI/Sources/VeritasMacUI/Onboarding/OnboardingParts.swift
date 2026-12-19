import SwiftUI
import VeritasDesign

/// Veritas's line for a step, in large type.
struct SaysText: View {
	let text: String
	var size = TextSize.display

	init(_ text: String, size: TextSize = .display) {
		self.text = text
		self.size = size
	}

	var body: some View {
		Text(text)
			.font(.text(size, weight: .bold))
			.foregroundStyle(.textPrimary)
			.fixedSize(horizontal: false, vertical: true)
			.accessibilityAddTraits(.isHeader)
	}
}

struct SaysLine: View {
	let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(text)
			.font(.text(.heading))
			.foregroundStyle(.textSecondary)
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: 520, alignment: .leading)
	}
}

/// One answer the person can pick. It stays selected until Continue; it never advances on its own.
struct AnswerTile: View {
	let title: String
	let line: String?
	let isSelected: Bool
	let identifier: String
	let action: () -> Void

	init(_ title: String, line: String? = nil, isSelected: Bool, identifier: String, action: @escaping () -> Void) {
		self.title = title
		self.line = line
		self.isSelected = isSelected
		self.identifier = identifier
		self.action = action
	}

	var body: some View {
		Button(action: action) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(title)
					.font(.text(.heading, weight: .semibold))
				if let line {
					Text(line)
						.font(.text(.body))
						.foregroundStyle(isSelected ? Color.textOnAccent.opacity(0.85) : Color.textSecondary)
				}
			}
			.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
			.padding(.horizontal, Spacing.s4)
			.padding(.vertical, Spacing.s3)
			.foregroundStyle(isSelected ? Color.textOnAccent : Color.textPrimary)
			.background(isSelected ? Color.accentFill : Color.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
			.overlay {
				RoundedRectangle(cornerRadius: Radius.section).strokeBorder(isSelected ? Color.clear : Color.edgeGrouped)
			}
			.contentShape(.rect(cornerRadius: Radius.section))
			.motion(.fast, value: isSelected)
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier(identifier)
	}
}

/// A small pill that is on or off, or one of several.
struct AnswerChip: View {
	let title: String
	let isSelected: Bool
	let identifier: String
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: Spacing.s1) {
				if isSelected {
					Image(systemName: "checkmark")
						.font(.system(size: 11, weight: .bold))
				}
				Text(title)
			}
			.font(.text(.body, weight: .medium))
			.padding(.horizontal, Spacing.s3)
			.frame(height: Size.control)
			.foregroundStyle(isSelected ? Color.textOnAccent : Color.textPrimary)
			.background(isSelected ? Color.accentFill : Color.surfaceGrouped, in: .capsule)
			.overlay { Capsule().strokeBorder(isSelected ? Color.clear : Color.edgeControl) }
			.contentShape(.capsule)
			.motion(.fast, value: isSelected)
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier(identifier)
	}
}

/// Lays children left to right and wraps them onto new rows.
struct WrappingRows: Layout {
	var spacing = Spacing.s2

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		arrange(in: proposal.width ?? .infinity, subviews: subviews).size
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		let result = arrange(in: bounds.width, subviews: subviews)
		for (index, origin) in result.origins.enumerated() {
			subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
		}
	}

	private func arrange(in width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
		var origins: [CGPoint] = []
		var x: CGFloat = 0
		var y: CGFloat = 0
		var rowHeight: CGFloat = 0
		var widest: CGFloat = 0
		for subview in subviews {
			let size = subview.sizeThatFits(.unspecified)
			if x > 0, x + size.width > width {
				x = 0
				y += rowHeight + spacing
				rowHeight = 0
			}
			origins.append(CGPoint(x: x, y: y))
			x += size.width + spacing
			rowHeight = max(rowHeight, size.height)
			widest = max(widest, x - spacing)
		}
		return (CGSize(width: widest, height: y + rowHeight), origins)
	}
}

/// One step's content, scrollable, in the reading column, with the step's
/// buttons in a footer below it that never scrolls, so Continue stays in
/// the window however short it is.
struct StepScroll<Content: View, Actions: View>: View {
	var width: CGFloat = 640
	@ViewBuilder let content: Content
	@ViewBuilder let actions: Actions

	var body: some View {
		VStack(spacing: 0) {
			ScrollView {
				column {
					VStack(alignment: .leading, spacing: Spacing.s4) {
						content
					}
				}
				.padding(.top, Spacing.s7)
				.padding(.bottom, Spacing.s4)
			}
			.scrollBounceBehavior(.basedOnSize)
			column { actions }
				.padding(.top, Spacing.s2)
				.padding(.bottom, Spacing.s7)
				.accessibilityElement(children: .contain)
				.accessibilityIdentifier("onboarding.actions")
		}
	}

	private func column(@ViewBuilder _ inner: () -> some View) -> some View {
		inner()
			.frame(maxWidth: width, alignment: .leading)
			.padding(.horizontal, Spacing.s7)
			.frame(maxWidth: .infinity, alignment: .leading)
	}
}

extension View {
	/// The step's primary button: Continue, or what it is called there.
	func primaryAction() -> some View {
		self
			.buttonStyle(.primary)
			.controlSize(.large)
			.keyboardShortcut(.defaultAction)
	}
}
