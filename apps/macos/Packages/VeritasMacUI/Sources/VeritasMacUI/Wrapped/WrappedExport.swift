import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasDesign
import VeritasKit

/// Saves Wrapped as a picture or a PDF. A share card is one PNG, and so is
/// the whole wall; the PDF is portrait, one story moment per page, with real
/// text. All of them come from the same views as the screen, drawn here on the Mac.
@MainActor
enum WrappedExport {
	/// A card is 1080 by 1350 pixels.
	static let scale: CGFloat = 2

	static func card(_ moment: WrappedMoment, credit: String) -> some View {
		WrappedMomentView(moment: moment, style: .card(credit: credit))
			.frame(width: WrappedCanvas.card.width, height: WrappedCanvas.card.height)
	}

	/// The wall as one landscape picture, 2560 by 1600 pixels, credited at its foot.
	static func wall(_ moments: [WrappedMoment], year: Int32, credit: String) -> some View {
		let surface = WrappedTheme.of(.opening)
		return ZStack(alignment: .bottomLeading) {
			surface.background
			WrappedWall(moments: moments, year: year)
			Text(credit)
				.font(.text(.caption, weight: .medium))
				.foregroundStyle(surface.ink.opacity(0.9))
				.padding(.horizontal, WrappedGrid.margin)
				.padding(.bottom, Spacing.s6)
		}
		.frame(width: WrappedCanvas.wall.width, height: WrappedCanvas.wall.height)
		.environment(\.colorScheme, .dark)
	}

	static func png(_ moment: WrappedMoment, credit: String) -> Data? {
		png(of: card(moment, credit: credit))
	}

	static func png(_ card: WrappedShareCard) -> Data? {
		if card.isWall { return png(of: wall(card.wallMoments, year: card.year, credit: card.credit)) }
		return card.moment.flatMap { png($0, credit: card.credit) }
	}

	static func png(of view: some View) -> Data? {
		let renderer = ImageRenderer(content: view)
		renderer.scale = scale
		guard let image = renderer.cgImage else { return nil }
		return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
	}

	/// One portrait page per moment, drawn as vectors so the text stays selectable.
	static func pdf(_ moments: [WrappedMoment], credit: String) -> Data? {
		let data = NSMutableData()
		var box = CGRect(origin: .zero, size: WrappedCanvas.card)
		guard let consumer = CGDataConsumer(data: data as CFMutableData),
			let context = CGContext(consumer: consumer, mediaBox: &box, nil)
		else { return nil }
		for moment in moments {
			ImageRenderer(content: card(moment, credit: credit)).render { _, draw in
				context.beginPDFPage(nil)
				draw(context)
				context.endPDFPage()
			}
		}
		context.closePDF()
		return data as Data
	}

	static func savePNG(card: WrappedShareCard, workspace: WorkspaceModel) async {
		guard card.isWall || card.moment != nil else { return }
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.png]
		panel.nameFieldStringValue = card.fileName
		panel.canCreateDirectories = true
		panel.isExtensionHidden = false
		panel.prompt = "Save"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		do {
			try write(png(card), to: url)
		} catch {
			workspace.alert = ErrorAlert(title: card.isWall ? "Couldn't save the picture" : "Couldn't save the card", message: "\(error.localizedDescription) Try again, or choose another folder.")
		}
	}

	static func savePDF(model: WrappedModel, choice: WrappedPDFChoice, workspace: WorkspaceModel) async {
		guard let story = model.pdfStory(choice) else { return }
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.pdf]
		panel.nameFieldStringValue = model.pdfFileName(choice)
		panel.canCreateDirectories = true
		panel.isExtensionHidden = false
		panel.prompt = "Save"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		do {
			try write(pdf(story.moments, credit: story.credit), to: url)
		} catch {
			workspace.alert = ErrorAlert(title: "Couldn't save Wrapped", message: "\(error.localizedDescription) Try again, or choose another folder.")
		}
	}

	private static func write(_ data: Data?, to url: URL) throws {
		guard let data else { throw CocoaError(.fileWriteUnknown) }
		try data.write(to: url, options: .atomic)
	}
}
