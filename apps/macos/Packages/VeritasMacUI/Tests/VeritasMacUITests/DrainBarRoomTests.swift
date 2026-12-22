import AppKit
import SwiftUI
import Testing
@testable import VeritasMacUI

/// The one-month table draws each envelope's drain bar beside its name once it
/// is at least EnvelopeLayout.widthWithBar wide, as a person sees after
/// choosing 1 Month in a wide window.
@MainActor
struct DrainBarRoomTests {
	@MainActor final class Measured {
		var bar: CGFloat = -1
	}

	@Test(arguments: [
		("Groceries", EnvelopeLayout.widthWithBar),
		("Groceries", 1000),
		("Envelope 1.1 Supercalifragilisticexpialidociousandthensomemoreletters", EnvelopeLayout.widthWithBar),
		("Envelope 1.1 Supercalifragilisticexpialidociousandthensomemoreletters", 1000)
	])
	func aTableWideEnoughForTheBarDrawsIt(name: String, width: CGFloat) async throws {
		let measured = Measured()
		let grid = EnvelopeGrid(dense: false) {
			Text(name).lineLimit(1)
		} bar: {
			DrainBar(fill: 0.5, tone: .available)
				.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured.bar = $0 }
		} budgeted: {
			Text("$400.00")
		} spent: {
			Text("-$120.00")
		} available: {
			Text("$280.00")
		}
		let host = NSHostingView(rootView: grid.frame(width: width))
		host.frame = CGRect(x: 0, y: 0, width: width, height: 40)
		host.layoutSubtreeIfNeeded()
		for _ in 0..<20 where measured.bar < 0 {
			try await Task.sleep(for: .milliseconds(10))
			host.layoutSubtreeIfNeeded()
		}
		#expect(measured.bar >= 100, "\(name) at \(Int(width)): the bar is \(measured.bar) wide")
	}
}
