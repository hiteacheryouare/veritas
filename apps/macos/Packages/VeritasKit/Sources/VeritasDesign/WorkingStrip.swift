import SwiftUI

/// What a long job shows at the bottom of the window, in the undo toast's place: what is running, a bar once its size is
/// known, and Cancel where it can be cancelled. A finished one says what was saved and offers it in Finder.
public struct WorkingStrip: View {
	public struct Action {
		let title: String
		let isDisabled: Bool
		let run: () -> Void

		public init(_ title: String, isDisabled: Bool = false, run: @escaping () -> Void) {
			self.title = title
			self.isDisabled = isDisabled
			self.run = run
		}
	}

	public enum Stage {
		/// A spinner while `fraction` isn't known.
		case working(fraction: Double?)
		case saved(SealedPage?)
	}

	static let barWidth: CGFloat = 140

	let line: String
	let stage: Stage
	let action: Action?

	public init(_ line: String, stage: Stage, action: Action? = nil) {
		self.line = line
		self.stage = stage
		self.action = action
	}

	public var body: some View {
		HStack(spacing: Spacing.s3) {
			switch stage {
			case .working(nil): WorkingMark()
			case .saved(let page?): page
			default: EmptyView()
			}
			Text(line)
				.font(.text(.body))
				.foregroundStyle(.textPrimary)
				.lineLimit(1)
				.truncationMode(.middle)
				.accessibilityIdentifier("working.line")
			if case .working(let fraction?) = stage {
				ProgressBar(fraction)
					.frame(width: Self.barWidth)
					.accessibilityIdentifier("working.bar")
			}
			if let action {
				Button(action.title, action: action.run)
					.buttonStyle(.ghost)
					.controlSize(.small)
					.disabled(action.isDisabled)
					.accessibilityIdentifier("working.action")
			}
		}
		.padding(.leading, hasPage ? Spacing.s3 : Spacing.s4)
		.padding(.trailing, action == nil ? Spacing.s4 : Spacing.s2)
		.padding(.vertical, hasPage ? Spacing.s3 : 0)
		.floatingBar(.raisedCard)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("working")
	}

	private var hasPage: Bool {
		if case .saved(_?) = stage { true } else { false }
	}
}

extension View {
	/// The solid raised bar the undo toast and the working strip share. The strip's shadow is the smaller one, so it doesn't
	/// darken a toast above it.
	func floatingBar(_ shadow: Shadow = .dialog) -> some View {
		frame(minHeight: Size.controlLarge)
			.background { RoundedRectangle(cornerRadius: Radius.section).fill(.surfaceRaised).shadow(shadow) }
			.overlay { RaisedEdge(cornerRadius: Radius.section) }
			.contentShape(.rect(cornerRadius: Radius.section))
	}
}
