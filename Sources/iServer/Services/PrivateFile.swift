import Darwin
import Foundation

/// Files in our Application Support directory must be private from the first
/// byte, including while replacing an older version. Never follow a symlink
/// at the directory or at the file being opened.
enum PrivateFile {
    private static func withDirectory<T>(_ directory: URL, _ body: (Int32) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let dir = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { throw POSIXError(.EACCES) }
        defer { close(dir) }
        var info = stat()
        guard fstat(dir, &info) == 0, info.st_uid == getuid(),
              info.st_mode & 0o7777 == 0o700 || fchmod(dir, 0o700) == 0 else { throw POSIXError(.EACCES) }
        return try body(dir)
    }

    static func read(_ url: URL, mode: mode_t = 0o600) throws -> Data? {
        try withDirectory(url.deletingLastPathComponent()) { dir in
            let fd = openat(dir, url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            if fd < 0 && errno == ENOENT { return nil }
            guard fd >= 0 else { throw POSIXError(.EACCES) }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
                  info.st_mode & S_IFMT == S_IFREG,
                  info.st_mode & 0o7777 == mode || fchmod(fd, mode) == 0 else { throw POSIXError(.EACCES) }
            return try FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() ?? Data()
        }
    }

    static func write(_ data: Data, to url: URL, mode: mode_t = 0o600) throws {
        try withDirectory(url.deletingLastPathComponent()) { dir in
            let temporary = ".\(url.lastPathComponent).\(UUID().uuidString)"
            let fd = openat(dir, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
            guard fd >= 0 else { throw POSIXError(.EACCES) }
            defer { unlinkat(dir, temporary, 0) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard fchmod(fd, mode) == 0 else { throw POSIXError(.EACCES) }
            try handle.write(contentsOf: data)
            try handle.close()
            guard renameat(dir, temporary, dir, url.lastPathComponent) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }
}
