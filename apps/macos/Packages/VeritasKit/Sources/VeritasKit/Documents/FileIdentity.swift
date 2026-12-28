import Foundation

/// Which file is at a path, whatever it's called.
struct FileIdentity: Equatable {
	private let device: dev_t
	private let inode: ino_t

	init?(_ url: URL) {
		var info = stat()
		guard lstat(url.path(percentEncoded: false), &info) == 0 else { return nil }
		device = info.st_dev
		inode = info.st_ino
	}
}
