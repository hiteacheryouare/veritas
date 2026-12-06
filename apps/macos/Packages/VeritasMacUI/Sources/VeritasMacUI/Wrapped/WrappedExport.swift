import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeritasKit

/// Saves Wrapped as a picture or a PDF. A share card is one PNG; the PDF is
/// portrait, one story moment per page, with real text. Both come from the
/// same views as the screen.
@MainActor
enum WrappedExport {
	/// A card is 1080 by 1350 pixels.
	static let scale: CGFloat = 2

	static func card(_ moment: WrappedMoment, credit: String) -> some View {
		WrappedMomentView(moment: moment, style: .card(credit: credit))
			.frame(width: WrappedCanvas.card.width, height: WrappedCanvas.card.height)
	}

	static func png(_ moment: WrappedMoment, credit: String) -> Data? {
		let renderer = ImageRenderer(content: card(moment, credit: credit))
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
		guard let moment = card.moment else { return }
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.png]
		panel.nameFieldStringValue = card.fileName
		panel.canCreateDirectories = true
		panel.isExtensionHidden = false
		panel.prompt = "Save"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		do {
			try write(png(moment, credit: card.credit), to: url)
		} catch {
			workspace.alert = ErrorAlert(title: "Couldn't save the card", message: error.localizedDescription)
		}
	}

	static func savePDF(model: WrappedModel, redacted: Bool, workspace: WorkspaceModel) async {
		guard let story = model.story(redacted: redacted) else { return }
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.pdf]
		panel.nameFieldStringValue = model.pdfFileName(redacted: redacted)
		panel.canCreateDirectories = true
		panel.isExtensionHidden = false
		panel.prompt = "Save"
		guard await panel.beginOnKeyWindow() == .OK, let url = panel.url else { return }
		do {
			try write(pdf(story.moments, credit: story.credit), to: url)
		} catch {
			workspace.alert = ErrorAlert(title: "Couldn't save Wrapped", message: error.localizedDescription)
		}
	}

	/// The archive's PDF: loads the year, then saves it.
	static func savePDF(year: Int32, redacted: Bool, workspace: WorkspaceModel) async {
		let model = WrappedModel(workspace: workspace, year: year)
		await model.load()
		await savePDF(model: model, redacted: redacted, workspace: workspace)
	}

	private static func write(_ data: Data?, to url: URL) throws {
		guard let data else { throw CocoaError(.fileWriteUnknown) }
		try data.write(to: url, options: .atomic)
	}
}
