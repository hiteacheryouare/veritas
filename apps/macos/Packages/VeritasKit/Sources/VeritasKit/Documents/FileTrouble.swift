import Foundation

/// The reasons a file can't be written that a person can act on, read from
/// the system's error or the one beneath it.
enum FileTrouble {
	case noPermission, readOnlyDrive, fullDrive, notThere

	init?(_ error: any Error) {
		let error = error as NSError
		switch (error.domain, error.code) {
		case (NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError), (NSPOSIXErrorDomain, Int(EROFS)): self = .readOnlyDrive
		case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)), (NSPOSIXErrorDomain, Int(EDQUOT)): self = .fullDrive
		case (NSCocoaErrorDomain, NSFileNoSuchFileError), (NSCocoaErrorDomain, NSFileReadNoSuchFileError), (NSPOSIXErrorDomain, Int(ENOENT)): self = .notThere
		case (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)): self = .noPermission
		default:
			if let beneath = error.userInfo[NSUnderlyingErrorKey] as? NSError, let found = FileTrouble(beneath) {
				self = found
			} else if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteNoPermissionError {
				self = .noPermission
			} else {
				return nil
			}
		}
	}
}
