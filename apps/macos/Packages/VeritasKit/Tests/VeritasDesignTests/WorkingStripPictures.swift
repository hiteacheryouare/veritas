import AppKit
import SwiftUI
import Testing
@testable import VeritasDesign

/// The strip, the undo toast and the rosette in each state, light and dark, drawn off screen into the folder VERITAS_STRIP_PICTURES names.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VERITAS_STRIP_PICTURES"] != nil))
struct WorkingStripPictures {
	private static let folder = ProcessInfo.processInfo.environment["VERITAS_STRIP_PICTURES"].map { URL(filePath: $0, directoryHint: .isDirectory) }

	private struct Scene<Content: View>: View {
		let size: CGSize
		@ViewBuilder let content: Content

		var body: some View {
			VStack(spacing: Spacing.s2) { content }
				.padding(.bottom, Spacing.s5)
				.frame(width: size.width, height: size.height, alignment: .bottom)
				.background(.surfaceWindow)
		}
	}

	/// Quirk: `ImageRenderer` can't draw the system's spinner, so these come from a window that never shows.
	private func save(_ name: String, _ view: some View) throws {
		let folder = try #require(Self.folder)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		for scheme in [ColorScheme.light, .dark] {
			let host = NSHostingView(rootView: view.veritasRootTint().environment(\.colorScheme, scheme))
			host.frame.size = host.fittingSize
			let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.isReleasedWhenClosed = false
			window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
			window.contentView = host
			defer { window.close() }
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.6))
			let (width, height) = (Int(host.bounds.width * 2), Int(host.bounds.height * 2))
			let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
			bitmap.size = host.bounds.size
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: folder.appending(path: "\(name)-\(scheme == .dark ? "dark" : "light").png"))
		}
	}

	private func scene(_ content: some View) -> some View {
		Scene(size: CGSize(width: 560, height: 150)) { content }
	}

	private func page() throws -> CGImage {
		let lines = VStack(alignment: .leading, spacing: 18) {
			Rectangle().fill(.accentFill).frame(height: 190)
			Text("Income statement").font(.system(size: 46, weight: .bold)).padding(.horizontal, 40)
			ForEach(0..<7, id: \.self) { _ in Rectangle().fill(.textPaper.opacity(0.18)).frame(height: 10).padding(.horizontal, 40) }
			Spacer()
		}
		.foregroundStyle(.textPaper)
		.frame(width: 612, height: 798)
		.background(.surfacePaper)
		.environment(\.colorScheme, .light)
		return try #require(ImageRenderer(content: lines).cgImage)
	}

	@Test func theStrip() throws {
		let cancel = WorkingStrip.Action("Cancel") {}, show = WorkingStrip.Action("Show in Finder") {}
		let sealed = SealedPage(picture: try page(), budget: "Home Budget", year: "2026", elapsed: 1)
		let running = WorkingStrip("Exporting Home Budget", stage: .working(fraction: 0.62), action: cancel)
		try save("strip-running-bar", scene(running))
		try save("strip-running-size-unknown", scene(WorkingStrip("Exporting Home Budget", stage: .working(fraction: nil), action: cancel)))
		try save("strip-undo-no-cancel", scene(WorkingStrip("Undoing the last change", stage: .working(fraction: nil))))
		try save("strip-done", scene(WorkingStrip("Saved Home Budget.json", stage: .saved(nil), action: show)))
		try save("strip-done-seal", scene(WorkingStrip("Saved Income statement 2026.pdf", stage: .saved(sealed), action: show)))
		try save("strip-with-undo-toast", scene(Group {
			ToastPicture()
			running
		}))
		try save("strip-seal-with-undo-toast", Scene(size: CGSize(width: 560, height: 220)) {
			ToastPicture()
			WorkingStrip("Saved Income statement 2026.pdf", stage: .saved(sealed), action: show)
		})
	}

	@Test func theUndoToast() throws {
		let messages = [
			"plain": "Deleted the transaction",
			"two-lines": "Deleted the transaction and the whole transaction in Joint checking that it belonged to",
			"longest": "Deleted 12 transactions, their matching rows in other accounts and the whole transactions those belonged to. Some of this was already reconciled, so 3 accounts may no longer match your statements"
		]
		for (name, message) in messages {
			let center = ToastCenter()
			center.show(message) {}
			try save("toast-\(name)", ToastOverlay(center: center).frame(width: 560, height: 150).background(.surfaceWindow))
		}
	}

	@Test func theSealComingDown() throws {
		let picture = try page()
		try save("seal-steps", HStack(spacing: Spacing.s5) {
			ForEach([0.1, 0.25, 0.35, 0.45, 0.6], id: \.self) { SealedPage(picture: picture, budget: "Home Budget", year: "2026", elapsed: $0) }
		}
		.scaleEffect(2)
		.frame(width: 800, height: 200)
		.background(.surfaceWindow))
	}

	@Test func theRosette() throws {
		func wait(_ fraction: Double?, _ line: String) -> some View {
			VStack(spacing: Spacing.s3) {
				WaitRosette(fraction: fraction, label: "Loading")
				Text(line).font(.text(.caption)).foregroundStyle(.textSecondary)
			}
			.frame(width: 180)
		}
		try save("rosette-known", HStack { ForEach([0.1, 0.35, 0.7, 1], id: \.self) { wait($0, "Reading your budget…") } }
			.padding(Spacing.s5).background(.surfaceWindow))
		try save("rosette-size-unknown", HStack {
			ForEach([0.02, 0.4, 0.97], id: \.self) { place in
				VStack(spacing: Spacing.s3) {
					ZStack {
						RosetteLine().stroke(.accent.opacity(WaitRosette.faint), lineWidth: 0.8)
						RosetteTravel(from: place).stroke(.accent, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
					}
					.frame(width: WaitRosette.size, height: WaitRosette.size)
					Text("Opening Home Budget").font(.text(.caption)).foregroundStyle(.textSecondary)
				}
				.frame(width: 180)
			}
		}
		.padding(Spacing.s5).background(.surfaceWindow))
		try save("rosette-reduce-motion", VStack(spacing: Spacing.s3) {
			RosetteLine().stroke(.accent.opacity(WaitRosette.faint), lineWidth: 0.8).frame(width: WaitRosette.size, height: WaitRosette.size)
			HStack(spacing: Spacing.s2) {
				WorkingMark()
				Text("Opening Home Budget").font(.text(.caption)).foregroundStyle(.textSecondary)
			}
		}
		.frame(width: 180)
		.padding(Spacing.s5).background(.surfaceWindow))
	}
}

private struct ToastPicture: View {
	var body: some View {
		HStack(spacing: Spacing.s3) {
			Text("Deleted the transaction").font(.text(.body)).foregroundStyle(.textPrimary)
			Button("Undo") {}.buttonStyle(.ghost).controlSize(.small)
		}
		.padding(.leading, Spacing.s4)
		.padding(.trailing, Spacing.s2)
		.floatingBar()
	}
}
