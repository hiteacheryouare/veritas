import SwiftUI
import VeritasKit

private struct IdentityDirectoryKey: EnvironmentKey {
	static let defaultValue = IdentityDirectory.empty
}

extension EnvironmentValues {
	/// What every account and category shows beside its name, set once at the
	/// workspace so menus and rows deep in a screen don't need it passed down.
	var identities: IdentityDirectory {
		get { self[IdentityDirectoryKey.self] }
		set { self[IdentityDirectoryKey.self] = newValue }
	}
}
