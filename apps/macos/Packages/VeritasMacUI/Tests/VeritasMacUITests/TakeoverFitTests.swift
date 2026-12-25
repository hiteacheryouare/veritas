import AppKit
import SwiftUI
import Testing
import VeritasDesign
@testable import VeritasMacUI

/// A large takeover is capped at the dialog height, so a tall body scrolls inside
/// the card and the title and footer stay on it, as the CSV import's mapping does.
/// The card is placed from the window, never from the dialog being measured.
@MainActor
@Suite(.serialized)
struct TakeoverFitTests {
	typealias Real = TakeoverRealFitTests

	@MainActor
	final class Buttons {
		var frames: [String: CGRect] = [:]
	}

	@Test(arguments: Real.sizes)
	func aTallLargeTakeoverKeepsItsTitleAndFooterOnTheCard(window size: CGSize) async throws {
		let frame = Real.Frame()
		let buttons = Buttons()
		let window = TakeoverWindow(size: size) {
			Real.Presented(frame: frame, size: .large) {
				TakeoverDialog("Which column is which?") {
					VStack(alignment: .leading, spacing: Spacing.s3) {
						ForEach(0..<40, id: \.self) { row in
							Text("Column \(row)").frame(height: Size.control)
						}
					}
				} footer: {
					ForEach(["Cancel", "Import"], id: \.self) { label in
						Button(label) {}
							.buttonStyle(label == "Import" ? .primary : .secondary)
							.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { buttons.frames[label] = $0 }
					}
				}
			}
		}
		defer { window.close() }
		#expect(await window.until { buttons.frames.count == 2 && frame.rect.height > 0 })
		await window.settle(0.3)
		#expect(Real.misfit("a tall large takeover", frame, .large, in: size) == nil, "\(Real.misfit("a tall large takeover", frame, .large, in: size) ?? "")")
		let card = Real.card(.large, in: frame.window, dialog: frame.rect)
		for (label, button) in buttons.frames {
			#expect(card.insetBy(dx: -0.5, dy: -0.5).contains(button), "\(label) at \(button) sits on the card at \(card)")
		}
	}

	@Test func theCheckFailsADialogThatRunsOffTheCardsTop() {
		let frame = Real.Frame()
		let window = CGSize(width: 900, height: 600)
		frame.window = CGRect(origin: .zero, size: window)
		let card = Real.card(.large, in: frame.window, dialog: .zero)
		frame.rect = CGRect(x: card.minX, y: card.minY - 106, width: card.width, height: card.height)
		#expect(Real.misfit("shifted", frame, .large, in: window) != nil, "106 pt above the card, as before the card-height fix")
		frame.rect = card
		#expect(Real.misfit("on the card", frame, .large, in: window) == nil)
	}
}
