import Carbon
import Foundation
import Testing

struct MainEventLoopTests {
	/// The other thread asks first, because asking is what makes a thread the main one.
	@Test func theMainThreadKeepsTheMainEventLoop() async {
		let elsewhereIsMain = await withCheckedContinuation { answer in
			Thread.detachNewThread { answer.resume(returning: GetCurrentEventLoop() == GetMainEventLoop()) }
		}
		#expect(!elsewhereIsMain)
		#expect(await MainActor.run { GetCurrentEventLoop() == GetMainEventLoop() })
	}
}
