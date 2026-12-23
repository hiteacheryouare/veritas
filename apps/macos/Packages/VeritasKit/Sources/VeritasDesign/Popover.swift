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

// SwiftUI's `popover` is emitted into each caller, with a hidden opaque type descriptor.
// Returning it straight from `veritasPopover` let optimized callers in other modules see
// through to that type and fail to link, so the call stays inside these modifiers' bodies.
struct RaisedPopover<PopoverContent: View>: ViewModifier {
	let isPresented: Binding<Bool>
	let attachmentAnchor: PopoverAttachmentAnchor
	let arrowEdge: Edge?
	let popoverContent: () -> PopoverContent

	func body(content: Content) -> some View {
		content.popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) {
			popoverContent().popoverSurface()
		}
	}
}

struct RaisedItemPopover<Item: Identifiable, PopoverContent: View>: ViewModifier {
	let item: Binding<Item?>
	let attachmentAnchor: PopoverAttachmentAnchor
	let arrowEdge: Edge?
	let popoverContent: (Item) -> PopoverContent

	func body(content: Content) -> some View {
		content.popover(item: item, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) { item in
			popoverContent(item).popoverSurface()
		}
	}
}
