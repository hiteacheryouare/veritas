import AppKit
import VeritasCore
import VeritasDesign
import VeritasKit

/// A PDF as the pages it's drawn from, so a long one can be drawn a page at a time with the window still answering.
@MainActor
struct PagedPDF {
	typealias Page = (CGContext) -> Void

	let size: CGSize
	var info: [CFString: Any]?
	let pages: [Page]

	func data() -> Data? {
		guard let file = PDFInProgress(self) else { return nil }
		pages.forEach { $0(file.context) }
		return file.finished()
	}

	/// The same file, drawn with a rest after each page. Stopping the meter leaves nothing behind.
	func data(on meter: WorkMeter) async throws -> Data? {
		guard let file = PDFInProgress(self) else { return nil }
		let total = UInt64(pages.count)
		meter.move(to: WorkAmount(done: 0, total: total))
		for (index, page) in pages.enumerated() {
			try await rest(meter)
			page(file.context)
			meter.move(to: WorkAmount(done: UInt64(index + 1), total: total))
		}
		try await rest(meter)
		return file.finished()
	}

	/// Quirk: `Task.yield` comes straight back on the main actor. The window only takes clicks and draws if this waits for a timer.
	private func rest(_ meter: WorkMeter) async throws {
		try? await Task.sleep(for: .milliseconds(1))
		try meter.checkStopped()
	}

	/// A file's first page at the size the working strip shows it, for a screen with two pixels to a point.
	static func firstPage(of data: Data, fitting size: CGSize) -> CGImage? {
		guard let provider = CGDataProvider(data: data as CFData), let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
		let box = page.getBoxRect(.mediaBox)
		let (width, height) = (size.width * 2, size.height * 2)
		guard box.width > 0, box.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
			let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
		else { return nil }
		let scale = max(width / box.width, height / box.height)
		context.interpolationQuality = .high
		context.translateBy(x: (width - box.width * scale) / 2, y: height - box.height * scale)
		context.scaleBy(x: scale, y: scale)
		context.translateBy(x: -box.minX, y: -box.minY)
		context.drawPDFPage(page)
		return context.makeImage()
	}
}

@MainActor
private final class PDFInProgress {
	let context: CGContext
	private let data = NSMutableData()

	init?(_ pdf: PagedPDF) {
		var box = CGRect(origin: .zero, size: pdf.size)
		guard let consumer = CGDataConsumer(data: data as CFMutableData),
			let context = CGContext(consumer: consumer, mediaBox: &box, pdf.info as CFDictionary?)
		else { return nil }
		self.context = context
	}

	func finished() -> Data {
		context.closePDF()
		return data as Data
	}
}

/// Draws a PDF and saves it, as a job on the working strip. Nothing is written until every page is drawn.
@MainActor
enum PDFSaving {
	static let notSaved = "Couldn't save the PDF"

	struct Seal {
		let budget: String
		let year: String
	}

	/// `make` gives `nil` when there's nothing to draw, which it has already said why.
	static func save(to url: URL, sealed seal: Seal, workspace: WorkspaceModel, failure: String, _ make: @escaping @MainActor () async -> PagedPDF?) async {
		do {
			_ = try await workspace.working.run(WorkingWords.exporting(url.deletingPathExtension().lastPathComponent), saving: \.self) { meter in
				guard let pdf = await make() else { return WorkingJobs.Saved?.none }
				try meter.checkStopped()
				guard let data = try await pdf.data(on: meter) else { throw CocoaError(.fileWriteUnknown) }
				try data.write(to: url, options: .atomic)
				let picture = PagedPDF.firstPage(of: data, fitting: SealedPage.size)
				return WorkingJobs.Saved(url, page: WorkingJobs.SavedPage(picture: picture, budget: seal.budget, year: seal.year))
			}
		} catch FfiError.Cancelled {
		} catch {
			workspace.alert = ErrorAlert(title: failure, message: "\(error.localizedDescription) Try again, or choose another folder.")
		}
	}
}
