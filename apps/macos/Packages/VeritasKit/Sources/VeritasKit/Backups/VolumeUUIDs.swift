import Foundation
import VeritasCore

/// The UUID of the volume a backup folder is on, so the core can tell two
/// drives of one name, mounted at one path, apart.
final class VolumeUUIDs: VolumeReader, Sendable {
	func volumeUuid(path: String) -> String? {
		let folder = URL(filePath: path, directoryHint: .isDirectory)
		return try? folder.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
	}
}
