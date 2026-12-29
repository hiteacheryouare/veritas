import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

struct TimeZoneOffsetTests {
	/// The offset the core would find for a moment.
	private func offset(at moment: Date, in offsets: [TimeZoneOffset]) -> Int32? {
		offsets.last { $0.fromMs <= Int64(moment.timeIntervalSince1970 * 1000) }?.seconds
	}

	@Test(arguments: ["America/New_York", "Europe/Istanbul", "Asia/Kathmandu", "Australia/Lord_Howe", "UTC"])
	func everyMomentHasTheOffsetItHadThen(identifier: String) throws {
		let zone = try #require(TimeZone(identifier: identifier))
		let end = Date(timeIntervalSince1970: 1_798_700_000)
		let offsets = zone.offsets(through: end)
		for moment in stride(from: 1_420_070_400, through: end.timeIntervalSince1970, by: 5 * 60 * 60) {
			let moment = Date(timeIntervalSince1970: moment)
			#expect(offset(at: moment, in: offsets) == Int32(zone.secondsFromGMT(for: moment)), "\(moment)")
		}
		#expect(offsets.count < 40)
	}
}
