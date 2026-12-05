import SwiftUI
import VeritasKit

private struct IdentityDirectoryKey: EnvironmentKey {
	static let defaultValue = IdentityDirectory.empty
}

private struct TagDirectoryKey: EnvironmentKey {
	static let defaultValue = TagDirectory.empty
}

extension EnvironmentValues {
	/// Recolors a tag; `nil` where recoloring isn't offered.
	@Entry var setTagColor: ((String, String?) -> Void)? = nil

	/// Every tag and its chip color, set once at the workspace like `identities`.
	var tagDirectory: TagDirectory {
		get { self[TagDirectoryKey.self] }
		set { self[TagDirectoryKey.self] = newValue }
	}

	/// What every account and category shows beside its name, set once at the
	/// workspace so menus and rows deep in a screen don't need it passed down.
	var identities: IdentityDirectory {
		get { self[IdentityDirectoryKey.self] }
		set { self[IdentityDirectoryKey.self] = newValue }
	}
}
