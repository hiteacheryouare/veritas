import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// A large takeover is capped at the dialog height, so a tall body scrolls inside
/// the card and the title and footer stay on it, as the CSV import's mapping does.
/// The card is placed from the window, never from the dialog being measured.
@MainActor
@Suite(.serialized, .processGlobals)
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

	/// An export of a budget that uses everything lists more than the smallest window can hold.
	@Test func aLongConfirmScrollsItsMessageAndKeepsItsButtonsInTheWindow() async {
		let size = WorkspaceWindow.minimumSize
		let line = "24 split transactions are written as one row with their total, and the link between them is lost."
		for (count, scrolls) in [(1, false), (12, true)] {
			let buttons = Buttons()
			let window = TakeoverWindow(size: size) {
				Color.clear.takeoverConfirm(
					item: .constant(Lines(id: count)),
					title: { _ in "Before you save Household YNAB.zip" },
					message: { _ in Array(repeating: line, count: count).joined(separator: "\n\n") }
				) { _ in
					ConfirmButton("Save…") {}
						.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { buttons.frames["Save…"] = $0 }
				}
			}
			defer { window.close() }
			#expect(await window.until { buttons.frames["Save…"] != nil })
			await window.settle(0.3)
			let save = buttons.frames["Save…"] ?? .zero
			#expect(save.maxY <= window.window.frame.height - 2 * Spacing.s5 + 0.5, "\(count) lines: Save… at \(save) in \(window.window.frame.size)")
			#expect(window.scrollViews().isEmpty != scrolls, "\(count) lines")
		}
	}

	@Test(arguments: [TakeoverWindow.Key.return, .escape])
	func aScrollingConfirmStillTakesReturnAndEsc(key: TakeoverWindow.Key) async {
		var shown: Lines? = Lines(id: 1)
		var saved = 0
		let window = TakeoverWindow(size: WorkspaceWindow.minimumSize) {
			Color.clear.takeoverConfirm(
				item: Binding(get: { shown }, set: { shown = $0 }),
				title: { _ in "Before you save Household YNAB.zip" },
				message: { _ in Array(repeating: "The link between transfers is lost.", count: 40).joined(separator: "\n\n") }
			) { _ in
				ConfirmButton("Save…") { saved += 1 }
			}
		}
		defer { window.close() }
		#expect(await window.until { !window.scrollViews().isEmpty })
		await window.settle(0.3)
		await window.press(key)
		#expect(await window.until(10) { shown == nil }, "it closes")
		#expect(saved == (key == .return ? 1 : 0))
	}

	/// The buttons never move under the pointer, whichever message is the taller.
	@Test(arguments: [(1, 6), (6, 1), (12, 14)])
	func flippingAConfirmsSwitchMovesNothing(on: Int, off: Int) async throws {
		let buttons = Buttons()
		let choice = ActualNotesChoice()
		let words = { (count: Int) in Array(repeating: "The link between the two sides of each transfer is lost.", count: count).joined(separator: "\n\n") }
		let size = WorkspaceWindow.minimumSize
		let window = TakeoverWindow(size: size) {
			Color.clear.takeoverConfirm(
				item: .constant(Lines(id: 1)),
				title: { _ in "Before you save Household.zip" },
				message: { _ in words(choice.addsNotes ? on : off) },
				option: { _ in
					ConfirmOption(
						"Add notes for Actual", isOn: Binding(get: { choice.addsNotes }, set: { choice.addsNotes = $0 }),
						otherMessage: words(choice.addsNotes ? off : on), identifier: "option"
					)
				}
			) { _ in
				ConfirmButton("Save…") {}
					.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { buttons.frames["Save…"] = $0 }
			}
		}
		defer { window.close() }
		#expect(await window.until { buttons.frames["Save…"] != nil })
		await window.settle(0.3)
		let before = try #require(buttons.frames["Save…"])
		let toggle = try await window.middle(of: "option")
		#expect(before.maxY <= window.window.frame.height - 2 * Spacing.s5 + 0.5, "Save… at \(before)")

		window.click(toggle)
		#expect(await window.until(10) { !choice.addsNotes })
		await window.settle(0.3)
		#expect(buttons.frames["Save…"] == before)
		#expect(try await window.middle(of: "option") == toggle)
	}

	@Test(arguments: [1, 50])
	func theListOfChangesFitsTheSmallestWindow(count: Int) async throws {
		let size = WorkspaceWindow.minimumSize
		let line = "The target of a very long envelope name that has to wrap onto a second line changed from $5,000.00 to $6,000.00 to match its #goal line."
		let window = TakeoverWindow(size: size) {
			PresentedOnce(size: .medium) { ActualEditsSheet(lines: Array(repeating: line, count: count)) }
		}
		defer { window.close() }
		#expect(await window.until { window.center.entries.count == 1 })
		await window.settle(0.3)
		#expect(window.scrollViews().contains { ($0.documentView?.frame.height ?? 0) > $0.contentSize.height + 1 } == (count == 50))
		await window.press(.return)
		#expect(await window.until(10) { window.center.entries.isEmpty }, "Return is Done")
	}

	private struct Lines: Identifiable {
		let id: Int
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
