import os

/// Intervals under Instruments' Points of Interest, for timing the app's own
/// share of launching, opening a budget and switching pages (D1).
@MainActor
public enum Signposts {
	private static let poster = OSSignposter(subsystem: "app.veritas.Veritas", category: .pointsOfInterest)
	private static var launch: OSSignpostIntervalState?
	private static var opening: OSSignpostIntervalState?
	private static var page: OSSignpostIntervalState?

	public static func launchBegan() {
		launch = poster.beginInterval("Launch")
	}

	public static func firstFrame() {
		guard let launch else { return }
		poster.endInterval("Launch", launch)
		self.launch = nil
	}

	static func openBegan() {
		if let opening { poster.endInterval("Open budget", opening) }
		opening = poster.beginInterval("Open budget")
	}

	static func pageBegan(_ destination: Destination) {
		if let page { poster.endInterval("Page", page) }
		page = poster.beginInterval("Page", id: poster.makeSignpostID(), "\(String(describing: destination), privacy: .public)")
	}

	/// The page has what it shows. An open ends here too, once the first page
	/// after it is ready.
	public static func pageReady() {
		if let page {
			poster.endInterval("Page", page)
			self.page = nil
		}
		if let opening {
			poster.endInterval("Open budget", opening)
			self.opening = nil
		}
	}
}
