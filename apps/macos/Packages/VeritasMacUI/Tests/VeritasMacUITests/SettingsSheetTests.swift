import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The Settings dialog over the blurred Budget screen, light and dark, one picture per
/// section, into target/screenshots/settings.
@MainActor
@Suite(.serialized)
struct SettingsSheetScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/settings")
		.standardizedFileURL

	private func openBudget() async -> (WorkspaceModel, BudgetScreenModel) {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		workspace.isSettingsShown = true
		let screen = BudgetScreenModel(workspace: workspace, month: StubBudget.month)
		await screen.load()
		return (workspace, screen)
	}

	@Test func everySectionIsDrawnOverTheBlurredPage() async throws {
		let (workspace, screen) = await openBudget()
		for group in SettingsGroup.allCases where group != .assistant {
			let view = TakeoverHost(center: TakeoverCenter()) {
				BudgetScreen(workspace: workspace, screen: screen)
					.takeover(isPresented: .constant(true), size: .large) {
						SettingsPopup(model: workspace, group: group)
					}
			}
			.frame(width: 1000, height: 700)
			try render(view, named: "settings-\(group.rawValue)")
		}
	}

	/// Every category, with a bank note chosen so the line saying what it's based on shows.
	@Test func theIconPickerShowsItsCategories() throws {
		let before = AppPreferences.store.string(forKey: AppIconChoice.storageKey)
		defer { AppPreferences.store.set(before, forKey: AppIconChoice.storageKey) }
		for choice in [AppIconChoice.standard, .euroRivers] {
			AppPreferences.store.set(choice.rawValue, forKey: AppIconChoice.storageKey)
			for (isDark, form) in [(false, "daylight"), (true, "uv")] {
				try render(AppIconPicker(isDark: isDark).frame(width: Self.paneWidth).padding(Spacing.s4), named: "app-icons-\(choice.rawValue)-\(form)")
			}
		}
	}

	@Test func whatEachNoteIsBasedOnFitsItsLine() {
		for choice in AppIconCategory.bankNotes.icons {
			let line = NSHostingView(rootView: Text(AppIconWords.basis(choice) ?? "").font(.text(.caption)).fixedSize())
			#expect(line.fittingSize.width <= Self.paneWidth, "\(choice): \(line.fittingSize.width)")
		}
		#expect(AppIconPicker.columns(in: Self.paneWidth) == 8)
	}

	private static let paneWidth: CGFloat = 468

	@Test func theBackdropIsBootstrapSixsDialog() {
		#expect(Blur.scrim == 8)
		#expect(Motion.overlay.duration == 0.3)
		#expect(Motion.overlay.duration(reduceMotion: true) == Motion.Duration.fast)
		#expect(Easing.overlay.controlPoints == (0.22, 1, 0.36, 1))
		#expect(ColorToken.surfaceScrim.light == RGBA(0x000000, alpha: 0.5))
		#expect(ColorToken.surfaceScrim.dark == RGBA(0x000000, alpha: 0.65))
	}

	@Test func theBackdropEasesInSlowlyThenSettles() {
		let halfway = Motion.overlay.progress(at: 0.075)
		#expect(halfway > 0.5, "ease-out: a quarter of the time covers over half the change")
		#expect(Motion.overlay.progress(at: 0.3) == 1)
	}

	private func render(_ view: some View, named name: String) throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceWindow))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.5))
			host.frame.size = host.fittingSize
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
