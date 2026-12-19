import Foundation
import VeritasCore

/// The UUID of the volume a backup folder is on, so the core can tell two
/// drives of one name, mounted at one path, apart, and whether the volume
/// supports persistent IDs, which exFAT and FAT don't.
final class VolumeUUIDs: VolumeReader, Sendable {
	func volumeUuid(path: String) -> String? {
		try? folder(path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
	}

	func volumeSupportsPersistentIds(path: String) -> Bool? {
		try? folder(path).resourceValues(forKeys: [.volumeSupportsPersistentIDsKey])
			.volumeSupportsPersistentIDs
	}

	private func folder(_ path: String) -> URL {
		URL(filePath: path, directoryHint: .isDirectory)
	}
}
