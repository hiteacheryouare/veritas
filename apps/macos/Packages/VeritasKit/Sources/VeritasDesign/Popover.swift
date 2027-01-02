import AppKit
import SwiftUI

/// Popovers sit on solid `surface-raised` (design/system.md §3). A system popover
/// alone is glass on macOS 26 and later, and money is never on glass.
extension View {
	public func veritasPopover<Content: View>(
		isPresented: Binding<Bool>,
		attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
		arrowEdge: Edge? = nil,
		@ViewBuilder content: @escaping () -> Content
	) -> some View {
		modifier(RaisedPopover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge, popoverContent: content))
	}

	public func veritasPopover<Item: Identifiable, Content: View>(
		item: Binding<Item?>,
		attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
		arrowEdge: Edge? = nil,
		@ViewBuilder content: @escaping (Item) -> Content
	) -> some View {
		modifier(RaisedItemPopover(item: item, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge, popoverContent: content))
	}

	/// The popover's own background, for content that a popover presents.
	public func popoverSurface() -> some View {
		presentationBackground(Color.surfaceRaised)
	}
}

extension NSPopover {
	/// An AppKit popover whose SwiftUI content sits on `surface-raised` out to its
	/// edge and under its arrow, as `.veritasPopover` does for SwiftUI's. `content`
	/// gets the popover, so a choice inside it can close it.
	@MainActor
	public static func raised<Content: View>(@ViewBuilder _ content: (NSPopover) -> Content) -> NSPopover {
		let popover = NSPopover()
		popover.hasFullSizeContent = true
		let hosting = NSHostingController(rootView: IdealWidth { VStack(alignment: .leading, spacing: 0) { content(popover) } }.background(Color.surfaceRaised.ignoresSafeArea()).veritasRootTint())
		hosting.sizingOptions = .preferredContentSize
		popover.contentViewController = hosting
		return popover
	}
}

/// An AppKit popover asks its content for a size with no width in mind, which gives
/// wrapping text one line's height. This sizes it as a SwiftUI popover does: at its
/// ideal width, and as tall as it is at that width.
private struct IdealWidth: Layout {
	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		guard let content = subviews.first else { return .zero }
		let width = proposal.width ?? content.sizeThatFits(.unspecified).width
		return content.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
	}
}

// SwiftUI's `popover` is emitted into each caller, with a hidden opaque type descriptor.
// Returning it straight from `veritasPopover` let optimized callers in other modules see
// through to that type and fail to link, so the call stays inside these modifiers' bodies.
struct RaisedPopover<PopoverContent: View>: ViewModifier {
	let isPresented: Binding<Bool>
	let attachmentAnchor: PopoverAttachmentAnchor
	let arrowEdge: Edge?
	let popoverContent: () -> PopoverContent
	@State private var leaving = Leaving()

	func body(content: Content) -> some View {
		content.popover(isPresented: isPresented.leaving(leaving, while: \.self), attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) {
			popoverContent().environment(\.leaving, leaving).popoverSurface()
		}
	}
}

struct RaisedItemPopover<Item: Identifiable, PopoverContent: View>: ViewModifier {
	let item: Binding<Item?>
	let attachmentAnchor: PopoverAttachmentAnchor
	let arrowEdge: Edge?
	let popoverContent: (Item) -> PopoverContent
	@State private var leaving = Leaving()

	func body(content: Content) -> some View {
		content.popover(item: item.leaving(leaving) { $0 != nil }, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) { item in
			popoverContent(item).environment(\.leaving, leaving).popoverSurface()
		}
	}
}

private extension Binding {
	/// A click outside closes a popover whatever it's doing, so a save still being checked is taken back as it goes.
	@MainActor
	func leaving(_ leaving: Leaving, while isShown: @escaping (Value) -> Bool) -> Binding {
		Binding(get: { wrappedValue }, set: { new in
			if !isShown(new) { _ = leaving.isAllowed() }
			wrappedValue = new
		})
	}
}
