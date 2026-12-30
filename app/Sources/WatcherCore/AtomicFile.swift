import Foundation

/// Replaces `url` with `data` (mode 0600) through a temp file in the same directory, creating the
/// directory if needed. Readers see either the old contents or the new ones, never a partial file.
public func writeAtomically(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    let suffix = ".tmp"
    var template = Array("\(url.path).XXXXXX\(suffix)".utf8CString)
    let fd = template.withUnsafeMutableBufferPointer { mkstemps($0.baseAddress!, Int32(suffix.utf8.count)) }
    guard fd >= 0 else { throw posixError() }
    let tmp = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    do {
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { throw posixError() }
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(tmp, url.path) == 0 else { throw posixError() }
    } catch {
        unlink(tmp)
        throw error
    }
}

private func posixError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}
