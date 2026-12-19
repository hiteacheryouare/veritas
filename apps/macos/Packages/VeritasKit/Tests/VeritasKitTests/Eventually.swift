import Foundation

/// Polls until `condition` holds. The ceiling is far past any loaded run, so a
/// busy machine makes a test slow, never wrong; the check after the wait says
/// what was expected.
func eventually(
	isolation: isolated (any Actor)? = #isolation,
	every interval: Duration = .milliseconds(10),
	_ condition: () async throws -> Bool
) async rethrows {
	let deadline = ContinuousClock.now + .seconds(120)
	while try await condition() == false, ContinuousClock.now < deadline, !Task.isCancelled {
		try? await Task.sleep(for: interval)
	}
}
