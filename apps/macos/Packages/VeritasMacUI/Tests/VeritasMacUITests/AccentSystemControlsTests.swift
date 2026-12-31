import AppKit
import SwiftUI
import Testing
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The accent reaching controls: SwiftUI's through `.tint` (drawn once per accent into
/// target/screenshots/accent and compared), and the AppKit parts Veritas owns.
@MainActor
@Suite(.serialized, .processGlobals)
struct AccentSystemControlsTests {
	static let output = URL(filePath: #filePath)
		.deletingLastPathComponent()
		.appending(path: "../../../../../../target/screenshots/accent")
		.standardizedFileURL

	private struct Prominent: View {
		@State private var on = true
		var body: some View {
			HStack(spacing: 20) {
				Toggle("Checkbox", isOn: $on).toggleStyle(.checkbox)
				Button("Default") {}.buttonStyle(.borderedProminent)
			}
			.padding(20)
			.tint(Color.accentFill)
		}
	}

	private struct Controls: View {
		@State private var on = true
		@State private var choice = 0
		var body: some View {
			HStack(spacing: 20) {
				Toggle("Switch", isOn: $on).toggleStyle(.switch)
				Toggle("Checkbox", isOn: $on).toggleStyle(.checkbox)
				Button("Default") {}.buttonStyle(.borderedProminent)
				ProgressView(value: 0.6).frame(width: 90)
				Picker("", selection: $choice) { Text("One").tag(0); Text("Two").tag(1) }
					.pickerStyle(.segmented).labelsHidden().frame(width: 120)
			}
			.padding(20)
			.tint(Color.accentFill)
		}
	}

	/// One window per appearance for the whole run: every window put on screen keeps
	/// an AppKit animation thread for the life of the process, and enough of them
	/// starve the thread pool the rest of the suite awaits on.
	private static let windows: [Bool: NSWindow] = Dictionary(uniqueKeysWithValues: [false, true].map { dark in
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
		window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		window.orderFrontRegardless()
		return (dark, window)
	})

	private func bitmap(of view: some View, dark: Bool) throws -> NSBitmapImageRep {
		let window = try #require(Self.windows[dark])
		let host = NSHostingView(rootView: view.background(.surfaceWindow).environment(\.controlActiveState, .key))
		host.frame.size = host.fittingSize
		window.setContentSize(host.frame.size)
		window.contentView = host
		window.makeKey()
		host.layoutSubtreeIfNeeded()
		RunLoop.main.run(until: .now.addingTimeInterval(0.4))
		let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: rep)
		return rep
	}

	private static func rgb(_ color: NSColor?) -> [Int] {
		guard let c = color?.usingColorSpace(.sRGB) else { return [] }
		return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { Int(($0 * 255).rounded()) }
	}

	/// The hue and saturation of the most saturated pixel, which is the control's fill.
	/// AppKit lightens or mutes a tint a little, so the hue is what carries the accent.
	private func strongestHue(_ rep: NSBitmapImageRep) -> (hue: Double, saturation: Double) {
		var best: (hue: Double, saturation: Double) = (0, 0)
		for y in 0..<rep.pixelsHigh {
			for x in 0..<rep.pixelsWide {
				guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
				if color.saturationComponent > best.saturation { best = (color.hueComponent, color.saturationComponent) }
			}
		}
		return best
	}

	private func hue(of fill: RGBA) -> Double {
		NSColor(srgbRed: fill.red, green: fill.green, blue: fill.blue, alpha: 1).hueComponent
	}

	@Test func checkboxAndDefaultButtonTakeTheChosenAccent() throws {
		try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
		defer { AccentSelection.shared.choice = .default }
		for choice in AccentChoice.samples {
			AccentSelection.shared.choice = choice
			for dark in [false, true] {
				let everyControl = try bitmap(of: Controls(), dark: dark)
				try #require(everyControl.representation(using: .png, properties: [:])).write(to: Self.output.appending(path: "controls-\(choice.id)-\(dark ? "dark" : "light").png"))
				let checked = try bitmap(of: Prominent(), dark: dark)
				let fill = dark ? choice.fill.dark : choice.fill.light
				let strongest = strongestHue(checked)
				if choice == .preset(.graphite) {
					#expect(strongest.saturation < 0.25, "graphite stays neutral, \(dark ? "dark" : "light")")
				} else {
					let gap = abs(strongest.hue - hue(of: fill))
					#expect(min(gap, 1 - gap) < 0.05, "\(choice), \(dark ? "dark" : "light"): the checkbox and default button take the accent's hue")
				}
			}
		}
	}

	@Test func textSelectionAndTheCaretUseTheAccent() {
		defer { AccentSelection.shared.choice = .default }
		let editor = NSTextView()
		for choice in AccentChoice.samples {
			AccentSelection.shared.choice = choice
			AccentTint.style(editor)
			#expect(Self.rgb(editor.insertionPointColor) == Self.rgb(ColorToken.accent.nsColor))
			let selection = editor.selectedTextAttributes[.backgroundColor] as? NSColor
			#expect(Self.rgb(selection) == Self.rgb(ColorToken.accentFill.nsColor.withAlphaComponent(0.4)))
		}
	}

	@Test func theAmountFieldDrawsItsOwnFocusRingInTheAccent() throws {
		defer { AccentSelection.shared.choice = .default }
		let field = FocusingTextField()
		field.takesFocus = false
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView?.addSubview(field)
		field.frame = NSRect(x: 10, y: 10, width: 100, height: 26)
		#expect(field.focusRingType == .none || field.focusRingType == .default)
		window.makeFirstResponder(field)
		for choice in AccentChoice.samples {
			AccentSelection.shared.choice = choice
			field.refreshBorder()
			let border = try #require(field.layer?.borderColor)
			let drawn = try #require(NSColor(cgColor: border)?.usingColorSpace(.sRGB))
			let want = try #require(ColorToken.focusRing.nsColor.usingColorSpace(.sRGB))
			#expect(abs(drawn.redComponent - want.redComponent) < 0.01 && abs(drawn.greenComponent - want.greenComponent) < 0.01 && abs(drawn.blueComponent - want.blueComponent) < 0.01, "\(choice)")
		}
	}

	/// An amount sits beside text fields in most forms, so it has their height and their fill.
	@Test(arguments: [ControlSize.regular, .large]) func theAmountFieldIsAsTallAsATextFieldAndFilledTheSame(size: ControlSize) throws {
		let amount = AmountFieldModel(amount: 1_250, style: .commaDot, reader: CoreAmountReader())
		let field = NSHostingController(rootView: AmountTextField(field: amount, takesFocus: false) { _ in }.frame(width: 140).controlSize(size))
		let text = NSHostingController(rootView: TextField("Name", text: .constant("Rent")).veritasField().frame(width: 140).controlSize(size))
		let room = CGSize(width: 400, height: 400)
		#expect(field.sizeThatFits(in: room).height == text.sizeThatFits(in: room).height)

		let view = FocusingTextField()
		view.takesFocus = false
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView?.addSubview(view)
		for name in [NSAppearance.Name.aqua, .darkAqua] {
			window.appearance = try #require(NSAppearance(named: name))
			view.viewDidChangeEffectiveAppearance()
			var want: CGColor?
			view.effectiveAppearance.performAsCurrentDrawingAppearance { want = ColorToken.surfaceField.nsColor.cgColor }
			#expect(view.layer?.backgroundColor == want, "\(name.rawValue)")
		}
		#expect(!view.isBezeled && !view.drawsBackground)
	}

	@Test func theAmountFieldHasTheFieldsEdgeAtRestInEveryAppearance() throws {
		let field = FocusingTextField()
		field.takesFocus = false
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView?.addSubview(field)
		let looks: [(NSAppearance.Name, Bool, ColorToken)] = [
			(.aqua, false, .edgeControl), (.darkAqua, false, .edgeControl), (.aqua, true, .textTertiary), (.darkAqua, true, .textTertiary)
		]
		for (name, increasesContrast, token) in looks {
			let appearance = try #require(NSAppearance(named: name))
			window.appearance = appearance
			field.viewDidChangeEffectiveAppearance()
			field.increasesContrast = increasesContrast
			var want: CGColor?
			appearance.performAsCurrentDrawingAppearance { want = token.nsColor.cgColor }
			#expect(field.layer?.borderWidth == 1 && field.layer?.borderColor == want, "\(name.rawValue), more contrast \(increasesContrast)")
			field.isEnabled = false
			let full = try #require(want).alpha
			#expect(abs(try #require(field.layer?.borderColor).alpha - full * 0.55) < 0.01, "\(name.rawValue), more contrast \(increasesContrast), turned off")
			field.isEnabled = true
		}
	}

	@Test func aSelectedRegisterRowIsTheAccentsSoftTint() {
		defer { AccentSelection.shared.choice = .default }
		AccentSelection.shared.choice = .preset(.pine)
		#expect(Self.rgb(AccentRowView.selectionColor) == Self.rgb(ColorToken.accentSoft.nsColor))
		#expect(AccentRowView().interiorBackgroundStyle == .normal, "the row's text keeps its colors")
	}
}
