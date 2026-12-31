import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

private enum Part: Hashable {
	case dialog, body, button
}

@MainActor
private final class Frames {
	var of: [Part: CGRect] = [:]
}

/// Where a dialog's title, body and footer land on its card, in a window that is never put on screen.
@MainActor
@Suite(.serialized)
struct TakeoverHeightTests {
	private struct Dialog: View {
		let frames: Frames
		let rows: Int

		var body: some View {
			TakeoverDialog("Edit rule") {
				VStack(spacing: 0) {
					ForEach(0..<rows, id: \.self) { row in
						Text("Row \(row)").frame(height: 30)
					}
				}
				.measured(.body, in: frames)
			} footer: {
				Button("Save") {}.measured(.button, in: frames)
			}
			.measured(.dialog, in: frames)
		}
	}

	private struct Confirm: ViewModifier {
		let frames: Frames

		func body(content: Content) -> some View {
			content.takeoverConfirm("Delete this rule?", isPresented: .constant(true), message: "It stops running on new transactions.") {
				ConfirmButton("Delete") {}.measured(.button, in: frames)
			}
		}
	}

	private func laidOut(_ parts: Set<Part>, of frames: Frames, in height: CGFloat, @ViewBuilder _ content: () -> some View) async throws -> [Part: CGRect] {
		let size = CGSize(width: 1000, height: height)
		let host = NSHostingView(rootView: TakeoverHost(center: TakeoverCenter(), content: content).frame(width: size.width, height: size.height))
		host.frame = CGRect(origin: .zero, size: size)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		defer { window.close() }
		var (last, still) = ([Part: CGRect](), 0)
		for _ in 0..<2_400 where still < 20 {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(25))
			let isSame = frames.of == last && Set(last.keys) == parts
			still = isSame ? still + 1 : 0
			last = frames.of
		}
		try #require(still == 20, "it settles: \(last)")
		return last
	}

	@Test(arguments: [(2, 700, 540), (60, 700, 540), (2, 460, 412), (60, 460, 412)] as [(Int, CGFloat, CGFloat)])
	func aLargeDialogFillsItsCard(rows: Int, window: CGFloat, card: CGFloat) async throws {
		let frames = Frames()
		let at = try await laidOut([.dialog, .body, .button], of: frames, in: window) {
			Color.clear.takeover(isPresented: .constant(true), size: .large) { Dialog(frames: frames, rows: rows) }
		}
		let (dialog, body, button) = try (#require(at[.dialog]), #require(at[.body]), #require(at[.button]))
		let top = (window - card) / 2
		#expect(abs(dialog.minY - top) <= 0.5 && abs(dialog.height - card) <= 0.5, "\(dialog)")
		#expect(abs(body.minY - (top + 56 + Spacing.s5)) <= 0.5, "\(body)")
		#expect(abs(button.midY - (top + card - 32)) <= 0.5, "\(button)")
	}

	@Test func whatOpensOverALargeDialogKeepsItsOwnHeight() async throws {
		func dialog(overLarge: Bool) async throws -> [Part: CGRect] {
			let frames = Frames()
			return try await laidOut([.dialog, .body, .button], of: frames, in: 700) {
				if overLarge {
					Color.clear.takeover(isPresented: .constant(true), size: .large) {
						Dialog(frames: Frames(), rows: 2)
							.takeover(isPresented: .constant(true), size: .small) { Dialog(frames: frames, rows: 2) }
					}
				} else {
					Color.clear.takeover(isPresented: .constant(true), size: .small) { Dialog(frames: frames, rows: 2) }
				}
			}
		}
		func confirm(overLarge: Bool) async throws -> [Part: CGRect] {
			let frames = Frames()
			return try await laidOut([.button], of: frames, in: 700) {
				if overLarge {
					Color.clear.takeover(isPresented: .constant(true), size: .large) {
						Dialog(frames: Frames(), rows: 2).modifier(Confirm(frames: frames))
					}
				} else {
					Color.clear.modifier(Confirm(frames: frames))
				}
			}
		}
		let alone = try await dialog(overLarge: false)
		#expect(alone[.dialog]?.height == 56 + 2 * 30 + 2 * Spacing.s5 + 64)
		#expect(try await dialog(overLarge: true) == alone)
		#expect(try await confirm(overLarge: true) == confirm(overLarge: false))
	}
}

private extension View {
	func measured(_ part: Part, in frames: Frames) -> some View {
		onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.of[part] = $0 }
	}
}
