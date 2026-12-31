import SwiftUI
import VeritasDesign
import VeritasKit

/// An import's budget filling the preview, once, when its file has been read (design/motion.md, Onboarding).
enum PreviewFill {
	/// Accounts, To Budget and envelopes arrive in order, over empty bars.
	case rows
	/// The bars fill.
	case bars

	/// When the bars start, and when the last of them is still.
	static let barsStart = 0.38
	static let end = barsStart + 2 * Motion.settle.duration

	enum Part {
		case account(Int)
		case toBudget
		case envelope(Int)

		/// The rows past the last step of their stretch arrive with it, so a big budget takes no longer.
		var step: Int {
			switch self {
			case .account(let index): min(index, 4)
			case .toBudget: 5
			case .envelope(let index): min(6 + index, 12)
			}
		}
	}
}

extension EnvironmentValues {
	/// `nil` unless the preview is filling.
	@Entry var previewFill: PreviewFill? = nil
}

extension View {
	/// Goes over the whole window, so the fill keeps its time while the preview is hidden.
	func fillsPreview(for flow: OnboardingFlow) -> some View { modifier(FillsPreview(flow: flow)) }

	/// Arrives in its turn while the preview fills, and by itself after that.
	func fills(_ part: PreviewFill.Part) -> some View { modifier(FillsInTurn(part: part)) }
}

private struct FillsPreview: ViewModifier {
	let flow: OnboardingFlow
	@State private var barsAreFilling = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		content
			.environment(\.previewFill, !flow.isArriving || reduceMotion ? nil : barsAreFilling ? .bars : .rows)
			.task(id: flow.isArriving) {
				defer { barsAreFilling = false }
				guard flow.isArriving else { return }
				guard await wait(PreviewFill.barsStart) else { return }
				barsAreFilling = true
				guard await wait(PreviewFill.end - PreviewFill.barsStart) else { return }
				flow.arrived()
			}
	}

	private func wait(_ seconds: Double) async -> Bool {
		(try? await Task.sleep(for: .seconds(seconds * Motion.timeScale))) != nil
	}
}

private struct FillsInTurn: ViewModifier {
	let part: PreviewFill.Part
	@Environment(\.previewFill) private var fill
	@State private var isIn = false

	func body(content: Content) -> some View {
		ZStack {
			// Two branches, so a fill that's cut short is complete at once.
			if fill == nil {
				content
			} else {
				content
					.shown(isIn, .staged(part.step))
					.onAppear { isIn = true }
			}
		}
		.motionTransition(fill == nil ? .reveal : .atOnce)
	}
}

private extension MotionTransition {
	static let atOnce = MotionTransition("atOnce", insertion: Side(.instant, fades: false), removal: Side(.leave))
}
