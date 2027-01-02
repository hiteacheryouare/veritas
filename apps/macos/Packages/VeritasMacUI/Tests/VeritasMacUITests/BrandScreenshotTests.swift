import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The places the logo appears, light and dark, into target/screenshots/brand.
@MainActor
@Suite(.processGlobals)
struct BrandScreenshotTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/brand")
		.standardizedFileURL

	/// The first launch's draw-on and every launch's logo at points along their
	/// clocks, at the size a 1028 by 640 window gives them.
	@Test func launchFrames() throws {
		let size = CGSize(width: 1028, height: 640)
		let capHeight = LaunchSplashView.capHeight(fitting: size)
		for style in [LaunchLockup.Style.drawOn, .appear] {
			for progress in [0.1, 0.3, 0.5, 0.65, 0.8, 1] {
				let frame = LaunchLockup(style: style, progress: progress, capHeight: capHeight)
					.foregroundStyle(.textOnBrand)
					.frame(width: size.width, height: size.height)
					.background(LinearGradient(colors: [.brand, .brandDeep], startPoint: .top, endPoint: .bottom))
					.environment(\.colorScheme, .dark)
				try render(frame, named: "launch-\(style == .drawOn ? "draw-on" : "appear")-\(Int(progress * 100))")
			}
		}
	}

	@Test func theLogoSpansSeventyPercentOfTheWindowAndLandsOnTheFirstScreen() {
		let size = CGSize(width: 1028, height: 640)
		let capHeight = LaunchSplashView.capHeight(fitting: size)
		#expect(abs(VeritasLockup.width(capHeight: capHeight) - size.width * 0.7) < 0.5)
		let target = CGRect(x: 400, y: 200, width: VeritasLockup.width(capHeight: StartHeader.lockupCapHeight), height: 39)
		let scale = LaunchSplashView.endScale(capHeight: capHeight, target: target)
		#expect(abs(VeritasLockup.width(capHeight: capHeight) * scale - target.width) < 0.01, "it ends at the first screen's size")
		let offset = LaunchSplashView.endOffset(from: CGRect(origin: .zero, size: size), to: target)
		#expect(offset == CGSize(width: target.midX - 514, height: target.midY - 320), "and on its centre")
		#expect(LaunchSplashView.endScale(capHeight: capHeight, target: nil) > 1, "with nothing to land on it grows as it fades")
		let landed = LaunchSplashView.pose(handoff: 1, style: .appear, capHeight: capHeight, frame: CGRect(origin: .zero, size: size), landing: .firstScreen(target))
		#expect(landed.backdrop == 0, "the gradient fades into the first screen")
		#expect(landed.accent == 1 && landed.white == 0, "whose lockup is in the accent")
		#expect(landed.opacity == 1, "while the logo lands on its lockup")
		let short = LaunchSplashView.capHeight(fitting: CGSize(width: 2400, height: 400))
		#expect(VeritasLockup.height(capHeight: short) <= 200.5, "a wide, short window keeps it within half the height")
	}

	/// Ryan: the lockup above the budget's name, at no less than design/brand's
	/// 11 pt cap height, reports where it draws so the launch logo lands on it.
	@Test func theSidebarLockupReportsWhereTheLaunchLogoLands() throws {
		var landed: CGRect?
		let lockup = SidebarLockup()
			.environment(\.sidebarLockupMoved) { landed = $0 }
		let host = NSHostingView(rootView: lockup.padding(20))
		host.frame.size = host.fittingSize
		let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView = host
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.2))
		let frame = try #require(landed)
		#expect(SidebarLockup.capHeight >= 11)
		#expect(abs(frame.width - VeritasLockup.width(capHeight: SidebarLockup.capHeight)) < 0.5, "the logo lands on the lockup's own width")
		#expect(frame.height >= VeritasLockup.height(capHeight: SidebarLockup.capHeight) + SidebarLockup.capHeight - 0.5, "with half the cap height clear above and below")
		try render(SidebarLockup().padding(Spacing.s4).frame(width: 240, alignment: .leading), named: "sidebar-lockup")
	}

	/// ST-9.1 and ST-2: an asset is red below zero; a liability is neutral there,
	/// and every account is green above zero, an overpaid card included.
	@Test func accountGraphs() throws {
		let cases: [(name: String, balances: [Int64], isLiability: Bool)] = [
			("account-graph-asset-crossing-zero", [42_000, 30_000, 12_000, -8_000, -21_000, -6_000, 9_000, 18_000], false),
			("account-graph-loan-paid-down", [-980_000, -968_000, -957_000, -945_000, -934_000, -922_000, -911_000, -900_000], true),
			("account-graph-card-overpaid", [-64_000, -41_000, -23_000, -9_000, 4_000, 12_000, 2_000, -5_000], true)
		]
		for item in cases {
			let points = item.balances.enumerated().map { BalancePoint(date: String(format: "2026-11-%02d", $0.offset + 1), balance: $0.element) }
			let graph = BalanceGraph(history: BalanceHistory(points: points, change: nil), format: MoneyFormat(), isLiability: item.isLiability)
				.frame(width: 760, height: 120)
				.padding(Spacing.s4)
			try render(graph, named: item.name)
		}
	}

	@Test func theGraphReadsTheCoresPlacement() {
		let overview = BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [
			SidebarGroup(name: "Cash", accounts: [SidebarAccount(id: "checking", name: "Checking", balance: -2_000)]),
			SidebarGroup(name: "Loans", accounts: [SidebarAccount(id: "mortgage", name: "Mortgage", balance: -980_000)], isLiability: true)
		])
		#expect(!overview.isLiability("checking"), "an overdrawn checking account the user pinned as an asset stays an asset")
		#expect(overview.isLiability("mortgage"))
		#expect(!overview.isLiability("unknown"))
	}

	/// The byline and the license line are Ryan's, word for word, and both names the byline credits hold the copyright.
	@Test func aboutCreditsTheLicensesHolders() throws {
		#expect(AboutView.copyright == "© 2026 Lattice & Company, Ryan Mullin, and contributors")
		let license = try String(contentsOf: Self.output.appending(path: "../../../LICENSE").standardizedFileURL, encoding: .utf8)
		let holders = try #require(license.split(whereSeparator: \.isNewline).first { $0.hasPrefix("Copyright ") })
		#expect(holders == "Copyright 2026 Lattice & Company, Ryan Mullin, and contributors.")
		for name in ["Lattice & Company", "Ryan Mullin"] {
			#expect(holders.contains(name), "\(name) in \(holders)")
		}
	}

	@Test func about() throws {
		let icon = NSImage(contentsOf: Self.output.appending(path: "../../../design/brand/app-icon/png/icon_128x128@2x.png").standardizedFileURL) ?? NSImage()
		try render(AboutView(icon: icon, version: "1.0.0-alpha-4", build: "4"), named: "about")
	}

	/// Each lockup as VeritasDesign draws it over the SVG the website uses, black on light and white on dark.
	@Test func latticeLockupsMatchTheirSources() throws {
		for (name, scheme, ground) in [("black", ColorScheme.light, Color.white), ("white", .dark, .black)] {
			for (layout, lockup, aspectRatio) in [
				("horizontal", AnyView(LatticeLockup()), LatticeLockup.aspectRatio),
				("stacked", AnyView(LatticeStackedLockup()), LatticeStackedLockup.aspectRatio)
			] {
				let source = try #require(NSImage(contentsOf: Self.output.appending(path: "../../../design/brand/lattice/lattice-and-company-\(layout)-\(name).svg").standardizedFileURL))
				#expect(abs(source.size.width / source.size.height - aspectRatio) < 0.01)
				try render(VStack(spacing: 24) {
					lockup.foregroundStyle(scheme == .dark ? .white : .black).frame(width: 480)
					Image(nsImage: source).resizable().aspectRatio(aspectRatio, contentMode: .fit).frame(width: 480)
				}.padding(24).background(ground).environment(\.colorScheme, scheme), named: "lattice-\(layout)-\(name)")
			}
		}
	}

	@Test func lockupSizes() throws {
		let sizes: [CGFloat] = [11, 16, 24, 40]
		let view = VStack(alignment: .leading, spacing: 24) {
			ForEach(sizes, id: \.self) { VeritasLockup(capHeight: $0).foregroundStyle(.accent) }
		}
		.padding(32)
		try render(view, named: "lockup-sizes")
	}

	@Test func theLockupScalesWithItsCapHeight() throws {
		let small = NSHostingView(rootView: VeritasLockup(capHeight: 10)).fittingSize
		let large = NSHostingView(rootView: VeritasLockup(capHeight: 40)).fittingSize
		#expect(abs(large.width / small.width - 4) < 0.05, "\(small) \(large)")
		#expect(large.height >= 40 * 1.08, "the coin is taller than the caps")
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
			let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
			host.cacheDisplay(in: host.bounds, to: bitmap)
			let png = try #require(bitmap.representation(using: .png, properties: [:]))
			try png.write(to: Self.output.appending(path: "\(name)-\(suffix).png"))
		}
	}
}
