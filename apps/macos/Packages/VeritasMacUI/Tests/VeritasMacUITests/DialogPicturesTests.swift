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

	@Test func theInterestRowWithNoEnvelope() async throws {
		try await InterestScreens.on {
			let (_, typed) = try await InterestScreens.moveCountedTwice()
			for (name, pay) in [("interest-choose-envelope", typed), ("interest-about", try await InterestScreens.moveWhileAdding(typing: ""))] {
				pay.interestCategoryID = nil
				let window = shown(MoveMoneySheet(model: pay))
				defer { window.close() }
				await window.settle(1)
				try await picture(name, window)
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
