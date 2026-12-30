import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasDesign
@testable import VeritasKit
@testable import VeritasMacUI

/// How a dialog looks when Save stops, waits or asks for more, light and dark, into target/screenshots/dialogs.
@MainActor
@Suite(.serialized, .processGlobals)
struct DialogPicturesTests {
	private typealias Press = ConfirmButtonPressTests
	private static let output = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../../target/screenshots/dialogs")

	private func picture(_ name: String, _ window: TakeoverWindow) async throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		window.window.makeFirstResponder(nil)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			window.window.appearance = NSAppearance(named: appearance)
			await window.settle(0.6)
			let bitmap = try #require(window.host.bitmapImageRepForCachingDisplay(in: window.host.bounds))
			window.host.cacheDisplay(in: window.host.bounds, to: bitmap)
			try #require(bitmap.representation(using: .png, properties: [:])).write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}

	private func shown(_ view: some View, _ size: TakeoverSize = .medium, height: CGFloat = 900) -> TakeoverWindow {
		TakeoverWindow(size: CGSize(width: WorkspaceWindow.minimumSize.width, height: height)) { PresentedOnce(size: size) { view } }
	}

	@Test(arguments: [false, true]) func whySaveStopped(_ isSmallest: Bool) async throws {
		try await InterestScreens.on {
			try await PinnedClock.hold { clock in
				let (_, pay) = try await InterestScreens.moveCountedTwice()
				pay.interestCategoryID = "interest"
				pay.interest.type("0")
				await pay.refreshPreview()
				let window = shown(MoveMoneySheet(model: pay), height: isSmallest ? WorkspaceWindow.minimumSize.height : 900)
				defer { window.close() }
				_ = try await Press.enabled("moveMoney.save", in: window)
				await window.settle(0.6)
				clock.moveOn()
				pay.interest.type("100.00")
				try #require(window.keyDown(.return, at: clock.now))
				_ = try await Press.find("save.stopped", in: window)
				try await picture(isSmallest ? "stopped-smallest-window" : "stopped", window)
			}
		}
	}

	/// The dialog's content in a window that is never put on screen.
	private func drawn(_ pay: MoveMoneyModel) async throws -> NSWindow {
		let size = CGSize(width: Size.dialogMedium, height: 900)
		let host = NSHostingView(rootView: MoveMoneySheet(model: pay).tint(Color.accentFill).frame(width: size.width, height: size.height).background(.surfaceWindow))
		host.frame = CGRect(origin: .zero, size: size)
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.contentView = host
		for _ in 0..<40 {
			host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(25))
		}
		return window
	}

	private func picture(_ name: String, _ window: NSWindow) async throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		let host = try #require(window.contentView)
		var pictures: Set<Data> = []
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			window.appearance = NSAppearance(named: appearance)
			for _ in 0..<20 {
				host.layoutSubtreeIfNeeded()
				try await Task.sleep(for: .milliseconds(25))
			}
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let picture = try #require(bitmap.representation(using: .png, properties: [:]))
			try picture.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
			pictures.insert(picture)
		}
		#expect(pictures.count == 2, "\(name) is drawn, and in the dark too")
	}

	private func aboutFigure() async throws -> MoveMoneyModel {
		let pay = MoveMoneyModel(workspace: try await InterestScreens.workspace(.whole), fromID: "checking")
		await pay.load()
		pay.toID = "carloan"
		pay.typeAmount("100.00")
		await pay.refreshPreview()
		try #require(pay.interestIsEstimate)
		return pay
	}

	@Test func theInterestRowWithNoEnvelope() async throws {
		try await InterestScreens.on {
			for (name, pay) in [
				("interest-choose-envelope", try await InterestScreens.moveCountedTwice().1),
				("interest-empty", try await InterestScreens.moveWhileAdding(typing: "")),
				("interest-about", try await aboutFigure()),
			] {
				pay.interestCategoryID = nil
				try await picture(name, try await drawn(pay))
			}
		}
	}

	/// The note sits under the line, so the field keeps the place it has in the rows below, and a row without one stays a row high.
	@Test func theInterestNoteLeavesItsFieldInLine() async throws {
		try await InterestScreens.on {
			@MainActor func interestAndEscrow(_ pay: MoveMoneyModel) async throws -> (interest: CGRect, escrow: CGRect) {
				pay.showsEscrowAndFees = true
				let host = try #require(try await drawn(pay).contentView)
				let fields = TakeoverWindow.views(in: host, of: FocusingTextField.self).map { host.convert($0.bounds, from: $0) }.sorted { $0.minY < $1.minY }
				try #require(fields.count == 4, "the amount, interest, escrow and fees")
				return (fields[1], fields[2])
			}
			for envelope in [nil, "interest"] {
				let empty = try await InterestScreens.moveWhileAdding(typing: "")
				let filled = try await aboutFigure()
				(empty.interestCategoryID, filled.interestCategoryID) = (envelope, envelope)
				let noted = try await interestAndEscrow(empty)
				let plain = try await interestAndEscrow(filled)
				#expect(noted.interest.minX == plain.interest.minX && noted.interest.maxX == plain.interest.maxX)
				let rows = plain.escrow.midY - plain.interest.midY
				#expect(abs(rows - 2 * (Size.row + 1)) <= 1, "Interest and Principal are \(rows) pt")
				#expect(noted.escrow.midY - noted.interest.midY > rows + Spacing.s2)
			}
		}
	}

	@Test func newAccountStaysOpen() async throws {
		try await withAllFeaturesBudget { workspace in
			try await PinnedClock.hold { clock in
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				let terms = accounts.loanTermsEditor()
				let window = shown(NewAccountSheet(model: accounts, kind: .personalLoan, loan: terms), .small)
				defer { window.close() }
				try await window.waitForTextFocus()
				try await window.type("Boat loan")
				terms.rateText = "425"
				_ = try await Press.enabled("newAccount.add", in: window)
				clock.moveOn()
				try #require(window.keyDown(.return, at: clock.now))
				_ = try await Press.find("loan.rateWarning", in: window)
				try await picture("new-account-stays-open", window)
			}
		}
	}

	@Test func aBusySave() async throws {
		let window = shown(BusySheet().environment(\.appearsActive, true).environment(\.controlActiveState, .key), .small, height: 420)
		defer { window.close() }
		_ = try await Press.enabled("busy.save", in: window)
		await window.settle(0.6)
		try #require(window.keyDown(.return))
		try #require(await window.until(5) { Press.element("busy.save", in: window.host).map(Press.isEnabled) == false })
		try await picture("busy-save", window)
	}

	private struct BusySheet: View {
		@State private var press = SavePress()
		@Environment(\.dismissTakeover) private var dismiss

		var body: some View {
			TakeoverDialog("Transaction") {
				GroupedRows { LabeledRow("Payee") { Text("Corner Shop") } }
			} footer: {
				Button("Cancel", role: .cancel) { dismiss() }
					.buttonStyle(.secondary)
				SaveButton("Save", press: press) {
					$press.save("Save", lines: { LinesToRead() }, by: { _ in
						try? await Task.sleep(for: .seconds(20))
						return false
					}) { _ in }
				}
				.buttonStyle(.primary)
				.keyboardShortcut(.defaultAction)
				.accessibilityIdentifier("busy.save")
			}
			.readsBeforeSaving(LinesToRead(), $press)
		}
	}
}
