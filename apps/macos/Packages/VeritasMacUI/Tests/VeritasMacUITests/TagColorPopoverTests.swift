import AppKit
import SwiftUI
import Testing
import VeritasCore
@testable import VeritasKit
@testable import VeritasMacUI

/// A color typed in the tag color popover, by each way of leaving it, from Manage Tags and from a register row.
@MainActor
@Suite(.serialized, .processGlobals)
struct TagColorPopoverTests {
	private typealias Press = ConfirmButtonPressTests

	private enum Way: String, CaseIterable { case escape = "Esc", voiceOver = "VoiceOver's escape", returnKey = "Return", outside = "a click outside" }
	private enum Place: CaseIterable { case manageTags, register }

	private static let old = "#0288D1"

	private func press(_ key: String, _ code: UInt16, in popover: NSWindow) {
		for type in [NSEvent.EventType.keyDown, .keyUp] {
			let event = NSEvent.keyEvent(
				with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: popover.windowNumber,
				context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
			)!
			NSApp.sendEvent(event)
		}
	}

	/// The dimmed part of the window, which closes the dialog and its popover with it.
	private func clickOutside(_ window: TakeoverWindow) {
		let finishes = window.finishesTracking(at: .zero)
		defer { finishes() }
		for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
			let event = NSEvent.mouseEvent(
				with: type, location: CGPoint(x: 8, y: 8), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
			)!
			NSApp.sendEvent(event)
		}
	}

	/// The first tag's popover is still closing when the second one asks for its own.
	@Test func aTypedColorWhenAnotherTagIsPressed() async throws {
		try await withAllFeaturesBudget { workspace in
			let tags = workspace.tagDirectory.tags.map(\.name)
			try #require(tags.count > 1)
			for tag in tags.prefix(2) { #expect(await TagColorModel(workspace: workspace, tag: tag).save(Self.old)) }
			let window = TakeoverWindow(size: CGSize(width: 900, height: 900)) { PresentedOnce(size: .medium) { TagManagerSheet(workspace: workspace) } }
			defer { window.close() }
			await window.settle(0.6)
			let second = try await window.middle(of: "tag.\(tags[1])")
			window.click(try await window.middle(of: "tag.\(tags[0])"))
			try #require(await window.until(10) { Press.inPopover("tagColor.hex", of: window) != nil }, "the popover is open")
			let popover = try #require(Press.popovers(of: window).first)
			let field = try #require(popover.contentView.flatMap { TakeoverWindow.textField(in: $0) { _ in true } })
			popover.makeKey()
			#expect(popover.makeFirstResponder(field))
			let editor = try #require(popover.firstResponder as? NSTextView)
			editor.selectAll(nil)
			editor.insertText("#1A2B3C", replacementRange: NSRange(location: NSNotFound, length: 0))
			await window.settle()
			let steps = workspace.stepCount
			window.click(second)
			#expect(await window.until(10) { workspace.tagDirectory.color(of: tags[0]) == "#1A2B3C" })
			await window.settle(0.6)
			#expect(workspace.stepCount == steps + 1 && workspace.tagDirectory.color(of: tags[1]) == Self.old && workspace.alert == nil)
			#expect(Press.inPopover("tagColor.hex", of: window) != nil, "the second one's popover opens")
		}
	}

	@Test(arguments: Place.allCases, ["#1A2B3C", "#12"]) private func aTypedColor(_ place: Place, _ typed: String) async throws {
		for way in Way.allCases {
			try await withAllFeaturesBudget { workspace in
				let tag = try #require(workspace.tagDirectory.tags.first).name
				#expect(await TagColorModel(workspace: workspace, tag: tag).save(Self.old))
				let window = TakeoverWindow(size: CGSize(width: 900, height: 900)) { PresentedOnce(size: .medium) { TagManagerSheet(workspace: workspace) } }
				defer { window.close() }
				await window.settle(0.6)
				nonisolated(unsafe) var shown: NSPopover?
				let watch = NotificationCenter.default.addObserver(forName: NSPopover.didShowNotification, object: nil, queue: nil) { shown = $0.object as? NSPopover }
				defer { NotificationCenter.default.removeObserver(watch) }
				switch place {
				case .manageTags:
					window.click(try await window.middle(of: "tag.\(tag)"))
				case .register:
					let host = try #require(window.window.contentView)
					TagColorPopover.show(TagColorModel(workspace: workspace, tag: tag), relativeTo: CGRect(x: host.bounds.midX, y: host.bounds.midY, width: 20, height: 20), of: host)
				}
				try #require(await window.until(10) { Press.inPopover("tagColor.hex", of: window) != nil }, "the popover is open")
				let popover = try #require(Press.popovers(of: window).first)
				let field = try #require(popover.contentView.flatMap { TakeoverWindow.textField(in: $0) { _ in true } })
				popover.makeKey()
				#expect(popover.makeFirstResponder(field))
				let editor = try #require(popover.firstResponder as? NSTextView)
				editor.selectAll(nil)
				editor.insertText(typed, replacementRange: NSRange(location: NSNotFound, length: 0))
				await window.settle()

				let steps = workspace.stepCount
				switch way {
				case .returnKey: press("\r", 36, in: popover)
				// What AppKit does with a popover when a click lands outside it.
				case .outside: if let shown { shown.performClose(nil) } else { clickOutside(window) }
				case .escape: press("\u{1B}", 53, in: popover)
				case .voiceOver:
					let picker = try #require(Press.inPopover("tagColor.picker", of: window)), leave = NSSelectorFromString("accessibilityPerformCancel")
					try #require(picker.responds(to: leave))
					_ = picker.perform(leave)
				}

				let isColor = typed.count == 7, saves = isColor && way != .escape && way != .voiceOver, comment = Comment(rawValue: "\(typed), \(way.rawValue), \(place)")
				if way == .returnKey, !isColor {
					#expect(await window.until(10) { Press.inPopover("tagColor.problem", of: window) != nil }, comment)
				} else {
					#expect(await window.until(10) { Press.popovers(of: window).isEmpty }, comment)
				}
				#expect(await window.until(saves ? 10 : 1) { workspace.stepCount > steps } == saves, comment)
				#expect(await window.until(10) { workspace.tagDirectory.color(of: tag) == (saves ? typed : Self.old) }, comment)
				#expect(workspace.alert == nil, comment)
				if way == .escape || way == .voiceOver { #expect(!window.center.entries.isEmpty, comment) }
			}
		}
	}
}
