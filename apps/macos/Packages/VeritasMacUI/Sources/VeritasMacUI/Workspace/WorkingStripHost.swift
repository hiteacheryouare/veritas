import AppKit
import SwiftUI
import VeritasDesign
import VeritasKit

/// What the working strip and the undo toast know of each other: where the page's column is, and how tall the strip stands.
@MainActor @Observable
final class StripRoom {
	/// The page's column in the window, or `nil` when the window has no sidebar.
	var column: ClosedRange<CGFloat>?
	fileprivate(set) var height: CGFloat = 0

	/// How far up the toast sits while the strip is under it.
	var lift: CGFloat { height == 0 ? 0 : height + Spacing.s2 }
}

extension View {
	/// The column the strip and the toast are centered on.
	func holdsWorkingStrip() -> some View { modifier(StripColumn()) }
}

private struct StripColumn: ViewModifier {
	@Environment(StripRoom.self) private var room: StripRoom?

	func body(content: Content) -> some View {
		content
			.onGeometryChange(for: ClosedRange<CGFloat>.self) { $0.frame(in: .global).across } action: { room?.column = $0 }
			.onDisappear { room?.column = nil }
	}
}

/// The undo toast, above the strip while there is one.
struct LiftedToast: View {
	let center: ToastCenter
	@Environment(StripRoom.self) private var room: StripRoom?

	var body: some View {
		ToastOverlay(center: center, lift: room?.lift ?? 0)
	}
}

private extension CGRect {
	nonisolated var across: ClosedRange<CGFloat> { minX...max(minX, maxX) }
}

/// Mounted once over the whole window, dialogs included, so long work is always in view and can be cancelled. It sits under
/// the middle of the page's column, as the toast does, and no click outside it is caught.
struct WorkingStripHost: View {
	let jobs: WorkingJobs
	let room: StripRoom
	@State private var span: ClosedRange<CGFloat> = 0...0

	var body: some View {
		VStack(spacing: Spacing.s2) {
			ForEach(jobs.shown) { job in
				strip(job)
					.onHover { if job.saved != nil { jobs.isHovered = $0 } }
					.motionTransition(.rise)
			}
		}
		.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room.height = $0 }
		.padding(.horizontal, Spacing.s5)
		.padding(.leading, leading)
		.padding(.trailing, trailing)
		.padding(.bottom, Spacing.s5)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
		.onGeometryChange(for: ClosedRange<CGFloat>.self) { $0.frame(in: .global).across } action: { span = $0 }
		.motion(.sheet, value: jobs.shown.map(\.id))
	}

	private var leading: CGFloat { room.column.map { max($0.lowerBound - span.lowerBound, 0) } ?? 0 }
	private var trailing: CGFloat { room.column.map { max(span.upperBound - $0.upperBound, 0) } ?? 0 }

	@ViewBuilder private func strip(_ job: WorkingJobs.Job) -> some View {
		if let saved = job.saved {
			WorkingStrip(saved.line, stage: .saved(saved.page.map { SealedPage(picture: $0.picture, budget: $0.budget, year: $0.year) }), action: .init(WorkingWords.showInFinder) {
				NSWorkspace.shared.activateFileViewerSelecting([saved.file])
				jobs.dismiss(job)
			})
		} else {
			WorkingStrip(job.line, stage: .working(fraction: job.meter.amount?.fraction), action: job.canCancel ? .init(WorkingWords.cancel, isDisabled: job.isStopping) { job.cancel() } : nil)
		}
	}
}
