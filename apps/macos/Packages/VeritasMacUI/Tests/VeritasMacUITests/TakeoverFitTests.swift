import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// A large takeover is capped at the dialog height, so a tall body scrolls inside
/// the card and the title and footer stay on it, as the CSV import's mapping does.
@MainActor
@Suite(.serialized)
struct TakeoverFitTests {
	@MainActor
	final class Frames {
		var dialog: CGRect = .zero
		var buttons: [String: CGRect] = [:]
	}

	@Test(arguments: [CGSize(width: 1280, height: 800), CGSize(width: 900, height: 600)])
	func aTallLargeTakeoverKeepsItsTitleAndFooterOnTheCard(window size: CGSize) async throws {
		let frames = Frames()
		let window = TakeoverWindow(size: size) {
			PresentedOnce(size: .large) {
				TakeoverDialog("Match the columns") {
					VStack(alignment: .leading, spacing: Spacing.s3) {
						ForEach(0..<40, id: \.self) { row in
							Text("Column \(row)").frame(height: Size.control)
						}
					}
				} footer: {
					ForEach(["Cancel", "Import"], id: \.self) { label in
						Button(label) {}
							.buttonStyle(label == "Import" ? .primary : .secondary)
							.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.buttons[label] = $0 }
					}
				}
				.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.dialog = $0 }
			}
		}
		defer { window.close() }
		#expect(await window.until { frames.buttons.count == 2 && frames.dialog.height > 0 })
		await window.settle(0.3)
		let height = min(Size.dialogLargeHeight, size.height - 2 * Spacing.s5)
		let card = CGRect(x: frames.dialog.minX, y: frames.dialog.midY - height / 2, width: frames.dialog.width, height: height)
		let title = CGRect(x: frames.dialog.minX, y: frames.dialog.minY, width: frames.dialog.width, height: 56)
		#expect(frames.dialog.height <= height + 0.5, "the dialog is \(frames.dialog.height) tall on a \(height) card")
		for (name, frame) in [("title", title)] + frames.buttons.sorted(by: { $0.key < $1.key }).map({ ($0.key, $0.value) }) {
			#expect(card.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(name) at \(frame) sits on the card at \(card)")
		}
	}
}
