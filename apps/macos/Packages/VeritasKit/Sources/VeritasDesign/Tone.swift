import SwiftUI

/// A tone is a meaning drawn in color (design/system.md §2): act here, telling
/// you something, it worked, look before it hurts, something is wrong, no
/// opinion. Each one fills the same nine slots, so a component asks for a
/// slot and never picks a hex.
public enum Tone: String, CaseIterable, Sendable {
	case accent
	case info
	case success
	case warning
	case danger
	case neutral

	public var slots: ToneSlots {
		switch self {
		case .accent: AccentSelection.shared.palette.slots
		case .info: .info
		case .success: .success
		case .warning: .warning
		case .danger: .danger
		case .neutral: .neutral
		}
	}
}

public enum ToneSlot: String, CaseIterable, Sendable {
	/// The tone as a solid shape.
	case fill
	/// Text and symbols on `fill`.
	case onFill = "on-fill"
	/// The tone as text, a symbol or a link on any surface. Increase Contrast draws `inkStrong`.
	case ink
	case inkStrong = "ink-strong"
	/// The opaque background of a notice or a toned block.
	case wash
	case washStrong = "wash-strong"
	/// The hairline of a toned block. Increase Contrast draws the ink.
	case edge
	case ring
	case mark
}

public struct ToneSlots: Hashable, Sendable {
	public let fill: ColorToken
	public let onFill: ColorToken
	public let ink: ColorToken
	public let inkStrong: ColorToken
	public let wash: ColorToken
	public let washStrong: ColorToken
	public let edge: ColorToken
	public let ring: ColorToken
	public let mark: ColorToken

	public init(fill: ColorToken, onFill: ColorToken, ink: ColorToken, inkStrong: ColorToken, wash: ColorToken, washStrong: ColorToken, edge: ColorToken, ring: ColorToken, mark: ColorToken) {
		self.fill = fill
		self.onFill = onFill
		self.ink = ColorToken(light: ink.light, dark: ink.dark, increasedContrast: inkStrong)
		self.inkStrong = inkStrong
		self.wash = wash
		self.washStrong = washStrong
		self.edge = ColorToken(light: edge.light, dark: edge.dark, increasedContrast: ink)
		self.ring = ring
		self.mark = mark
	}

	public subscript(slot: ToneSlot) -> ColorToken {
		switch slot {
		case .fill: fill
		case .onFill: onFill
		case .ink: ink
		case .inkStrong: inkStrong
		case .wash: wash
		case .washStrong: washStrong
		case .edge: edge
		case .ring: ring
		case .mark: mark
		}
	}
}

public extension ColorToken {
	static func tone(_ tone: Tone, _ slot: ToneSlot) -> ColorToken {
		tone.slots[slot]
	}
}

public extension Color {
	static func tone(_ tone: Tone, _ slot: ToneSlot) -> Color {
		Color(ColorToken.tone(tone, slot))
	}
}

public extension ToneSlots {
	static let info = ToneSlots(
		fill: ColorToken(light: RGBA(0x007ea7), dark: RGBA(0x007ea7)),
		onFill: ColorToken(light: RGBA(0xffffff), dark: RGBA(0xffffff)),
		ink: ColorToken(light: RGBA(0x00688b), dark: RGBA(0x59bbe6)),
		inkStrong: ColorToken(light: RGBA(0x004a65), dark: RGBA(0xade4ff)),
		wash: ColorToken(light: RGBA(0xd6e5ed), dark: RGBA(0x273741)),
		washStrong: ColorToken(light: RGBA(0xc7dee8), dark: RGBA(0x2b414d)),
		edge: ColorToken(light: RGBA(0x92c4d6), dark: RGBA(0x365d70)),
		ring: ColorToken(light: RGBA(0x00688b), dark: RGBA(0x59bbe6)),
		mark: ColorToken(light: RGBA(0x007ea7), dark: RGBA(0x59bbe6))
	)

	static let success = ToneSlots(
		fill: ColorToken(light: RGBA(0x56e39f), dark: RGBA(0x56e39f)),
		onFill: ColorToken(light: RGBA(0x16161c), dark: RGBA(0x16161c)),
		ink: ColorToken(light: RGBA(0x036f46), dark: RGBA(0x56e39f)),
		inkStrong: ColorToken(light: RGBA(0x004f30), dark: RGBA(0x6bf5b0)),
		wash: ColorToken(light: RGBA(0xe0f1ec), dark: RGBA(0x273e36)),
		washStrong: ColorToken(light: RGBA(0xd7f0e6), dark: RGBA(0x2a493d)),
		edge: ColorToken(light: RGBA(0xb4edd3), dark: RGBA(0x346d54)),
		ring: ColorToken(light: RGBA(0x036f46), dark: RGBA(0x56e39f)),
		mark: ColorToken(light: RGBA(0x036f46), dark: RGBA(0x56e39f))
	)

	static let warning = ToneSlots(
		fill: ColorToken(light: RGBA(0xf5b700), dark: RGBA(0xf5b700)),
		onFill: ColorToken(light: RGBA(0x16161c), dark: RGBA(0x16161c)),
		ink: ColorToken(light: RGBA(0x7c5b02), dark: RGBA(0xf5b700)),
		inkStrong: ColorToken(light: RGBA(0x5a4100), dark: RGBA(0xffd88b)),
		wash: ColorToken(light: RGBA(0xf3ecd8), dark: RGBA(0x40361d)),
		washStrong: ColorToken(light: RGBA(0xf3e8ca), dark: RGBA(0x4d401b)),
		edge: ColorToken(light: RGBA(0xf4db94), dark: RGBA(0x745b14)),
		ring: ColorToken(light: RGBA(0x7c5b02), dark: RGBA(0xf5b700)),
		mark: ColorToken(light: RGBA(0x7c5b02), dark: RGBA(0xf5b700))
	)

	static let danger = ToneSlots(
		fill: ColorToken(light: RGBA(0xdb162f), dark: RGBA(0xdb162f)),
		onFill: ColorToken(light: RGBA(0xf5f5f7), dark: RGBA(0xf5f5f7)),
		ink: ColorToken(light: RGBA(0xc30225), dark: RGBA(0xff908a)),
		inkStrong: ColorToken(light: RGBA(0x900018), dark: RGBA(0xffd2ce)),
		wash: ColorToken(light: RGBA(0xf0d8de), dark: RGBA(0x423033)),
		washStrong: ColorToken(light: RGBA(0xefcbd2), dark: RGBA(0x503739)),
		edge: ColorToken(light: RGBA(0xe99ba6), dark: RGBA(0x784c4c)),
		ring: ColorToken(light: RGBA(0xc30225), dark: RGBA(0xff908a)),
		mark: ColorToken(light: RGBA(0xdb162f), dark: RGBA(0xff908a))
	)

	static let neutral = ToneSlots(
		fill: ColorToken(light: RGBA(0x6e6e78), dark: RGBA(0x6e6e78)),
		onFill: ColorToken(light: RGBA(0xf5f5f7), dark: RGBA(0xf5f5f7)),
		ink: ColorToken(light: RGBA(0x5d5d66), dark: RGBA(0xb0b0b9)),
		inkStrong: ColorToken(light: RGBA(0x44444d), dark: RGBA(0xdbdbe5)),
		wash: ColorToken(light: RGBA(0xe3e3e7), dark: RGBA(0x35353a)),
		washStrong: ColorToken(light: RGBA(0xdbdbdf), dark: RGBA(0x3e3e43)),
		edge: ColorToken(light: RGBA(0xbebec4), dark: RGBA(0x58585e)),
		ring: ColorToken(light: RGBA(0x5d5d66), dark: RGBA(0xb0b0b9)),
		mark: ColorToken(light: RGBA(0x6e6e78), dark: RGBA(0xb0b0b9))
	)
}
