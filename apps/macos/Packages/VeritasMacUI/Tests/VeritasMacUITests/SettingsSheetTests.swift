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
@Suite(.serialized, .processGlobals)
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
		for group in SettingsGroup.allCases {
			let view = TakeoverHost(center: TakeoverCenter()) {
				BudgetScreen(workspace: workspace, screen: screen)
					.takeover(isPresented: .constant(true), size: .large) {
						SettingsPopup(model: workspace, group: group)
					}
			}
			.frame(width: 1000, height: 700)
			try await render(view, named: "settings-\(group.rawValue)", showing: group == .tags ? "tag.gift" : nil)
		}
	}

	@Test func theTagsPageInEachOfItsStates() async throws {
		let (workspace, _) = await openBudget()
		#expect(await workspace.perform(.setTagsHidden(tags: ["gift"], hidden: true)))

		func draw(_ name: String, _ arrange: (TagManagerModel) async -> Void) async throws {
			let model = TagManagerModel(workspace: workspace)
			model.showsHidden = true
			await model.load()
			await arrange(model)
			let pane = TagsSettingsView(model: model).frame(width: TakeoverSize.large.width - Size.sidebar, height: 440, alignment: .top)
			try await render(pane, named: "tags-\(name)")
			model.showsHidden = false
		}

		try await draw("selected") { model in
			model.toggle("donation")
			model.toggle("japan-trip", extending: true)
		}
		try await draw("adding") { model in
			await model.startAdding()
			model.draft?.name = "road-trip"
			model.draft?.color = "#0288D1"
			model.draft?.description = "Two weeks in June"
		}
		try await draw("renaming") { model in
			await model.edit(.name("gift"))
			model.text = "medical"
			await model.save(.name("gift"))
			#expect(model.problem != nil)
		}
		try await draw("no-match") { model in
			model.search = "zzz"
			await model.load()
		}
		#expect(await workspace.perform(.setTagsHidden(tags: workspace.tagDirectory.tags.map(\.name), hidden: true)))
		try await draw("all-hidden") { model in
			model.showsHidden = false
			await model.load()
		}
		#expect(await workspace.perform(.deleteTags(tags: workspace.tagDirectory.tags.map(\.name))))
		try await draw("empty") { _ in }
	}

	/// A click on another group, or on the page behind Settings, takes the field away without it losing focus first.
	@Test func aFieldStillOpenWhenThePageGoesIsSaved() async throws {
		let (workspace, _) = await openBudget()
		let model = TagManagerModel(workspace: workspace)
		await model.load()
		let page = ShownPage()
		let window = UnshownWindow(size: CGSize(width: 800, height: 600)) { PageThatGoes(page: page, model: model) }
		defer { window.close() }
		_ = try await window.element("tag.description.gift")
		await model.edit(.description("gift"))
		_ = try await window.element("tag.descriptionField")
		model.text = "Birthdays"
		page.isShown = false
		for _ in 0..<250 where model.editing != nil {
			window.host.layoutSubtreeIfNeeded()
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(model.editing == nil && model.tags.first { $0.id == "gift" }?.description == "Birthdays")
	}

	/// Every category, with a bank note chosen so the line saying what it's based on shows.
	@Test func theIconPickerShowsItsCategories() async throws {
		let before = AppPreferences.store.string(forKey: AppIconChoice.storageKey)
		defer { AppPreferences.store.set(before, forKey: AppIconChoice.storageKey) }
		for choice in [AppIconChoice.standard, .euroRivers] {
			AppPreferences.store.set(choice.rawValue, forKey: AppIconChoice.storageKey)
			for (isDark, form) in [(false, "daylight"), (true, "uv")] {
				try await render(AppIconPicker(isDark: isDark).frame(width: Self.paneWidth).padding(Spacing.s4), named: "app-icons-\(choice.rawValue)-\(form)")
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

	/// It waits without holding the main thread, so what a page loads by itself is in the picture.
	/// `showing` is an element to wait for first.
	private func render(_ view: some View, named name: String, showing element: String? = nil) async throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
			let host = NSHostingView(rootView: view.tint(Color.accentFill).background(.surfaceWindow))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: appearance)
			window.isReleasedWhenClosed = false
			window.contentView = host
			defer { window.close() }
			if let element { _ = try await UnshownWindow.element(element, in: host) }
			for _ in 0..<25 {
				host.layoutSubtreeIfNeeded()
				try await Task.sleep(for: .milliseconds(20))
			}
			host.frame.size = host.fittingSize
			host.layoutSubtreeIfNeeded()
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}

@MainActor
@Observable
private final class ShownPage {
	var isShown = true
}

private struct PageThatGoes: View {
	let page: ShownPage
	let model: TagManagerModel

	var body: some View {
		if page.isShown { TagsSettingsView(model: model) }
	}
}
