import SwiftUI
import VeritasDesign
import VeritasKit

/// The sidebar header's content, with autumn's leaves or December's frost behind it. Text marked
/// `keepsClear` reports its frame here, so neither draws across it.
struct SeasonalHeader<Content: View>: View {
	let state: SeasonalState
	/// Holds the leaves at one time, for a picture.
	var leavesAt: Double?
	@ViewBuilder let content: Content
	@State private var textFrames: [String: CGRect] = [:]

	private var hasGround: Bool { state.layers.contains(.autumnLeaves) || state.layers.contains(.snow) }

	var body: some View {
		content
			.padding(.bottom, hasGround ? Spacing.s3 : 0)
			.coordinateSpace(.named(Clearing.space))
			.environment(\.clearingMoved) { id, frame in
				if textFrames[id] != frame { textFrames[id] = frame }
			}
			.background {
				SeasonalGround(state: state, clearOf: textFrames.keys.sorted().compactMap { textFrames[$0] }, leavesAt: leavesAt)
			}
	}
}

/// Reports a view's frame in the seasonal header, for the leaves and the frost to keep off.
private struct Clearing: ViewModifier {
	static let space = "seasonalHeader"

	let id: String
	@Environment(\.clearingMoved) private var moved

	func body(content: Content) -> some View {
		content
			.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { moved?(id, $0) }
			.onDisappear { moved?(id, nil) }
	}
}

extension View {
	func keepsClear(_ id: String) -> some View {
		modifier(Clearing(id: id))
	}
}

extension EnvironmentValues {
	@Entry var clearingMoved: ((String, CGRect?) -> Void)? = nil
}

/// What lies behind the header. Nothing here takes clicks or sits over text.
private struct SeasonalGround: View {
	let state: SeasonalState
	let clearOf: [CGRect]
	let leavesAt: Double?
	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.holdsStill) private var holdsStill
	@Environment(\.controlActiveState) private var activeState
	@Environment(\.launchCovers) private var isCovered

	var body: some View {
		ZStack {
			if state.layers.contains(.snow) {
				OncePerEvent(effect: .frost, name: "frost", marker: state.marker(for: .snow), isPreview: state.isPretend) { phase in
					if phase != .waiting { FrostPane(growingFrom: phase.start, clearOf: clearOf) }
				}
				.motionTransition(.fade)
			}
			if state.layers.contains(.autumnLeaves) {
				FallingLeaves(isRunning: activeState != .inactive && !isCovered, isStill: holdsStill ?? systemReduceMotion, clearOf: clearOf, moment: leavesAt)
					.motionTransition(.fade)
			}
		}
		.motion(.sheet, value: state.layers)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

extension CoinBack {
	init(_ side: CoinSide) {
		self = switch side {
		case .year(let year): .year(year)
		case .pumpkin: .pumpkin
		case .firework: .firework
		case .snowflake: .snowflake
		case .tree: .tree
		case .dreidel: .dreidel
		case .crescent: .crescent
		case .season(.spring): .blossom
		case .season(.summer): .sun
		case .season(.autumn): .leaf
		case .season(.winter): .snowflake
		}
	}
}

/// The stamp on the budget's birthday, pressed on once that day.
struct BirthdayStamp: View {
	let age: UInt32
	let seasonal: SeasonalState

	var body: some View {
		OncePerEvent(effect: .stamp, name: "stamp", marker: seasonal.marker(for: .budgetBirthday), isPreview: seasonal.isPretend) { phase in
			PlayedOnce(from: phase.start, length: PostageStamp.length) { time in
				PostageStamp(age: Int(age), height: Size.controlXL, time: phase == .waiting ? 0 : time)
			}
		}
	}
}
