import Darwin
import Foundation

/// Shared directory locks allow concurrent actions. A sole action briefly takes an exclusive lock to sweep its
/// own stale partial names before writing; it never sweeps while another cooperating action is running.
final class VideoActionDirectoryLease: Sendable {
    private let descriptor: Int32

    private init(descriptor: Int32) { self.descriptor = descriptor }

    deinit {
        _ = flock(descriptor, LOCK_UN)
        _ = close(descriptor)
    }

    static func acquire(directory: URL, output: URL) async throws -> VideoActionDirectoryLease {
        let descriptor = open(directory.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw failure(errno) }
        do {
            try Task.checkCancellation()
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
                ConvertRunner.removeStalePartials(of: output)
            } else if errno != EWOULDBLOCK && errno != EAGAIN {
                throw failure(errno)
            }
            // A concurrent cleanup is short. Wait without holding a thread; cancellation remains responsive.
            while flock(descriptor, LOCK_SH | LOCK_NB) != 0 {
                let error = errno
                guard error == EWOULDBLOCK || error == EAGAIN || error == EINTR else { throw failure(error) }
                try await Task.sleep(for: .milliseconds(20))
            }
            try Task.checkCancellation()
            return VideoActionDirectoryLease(descriptor: descriptor)
        } catch {
            _ = flock(descriptor, LOCK_UN)
            _ = close(descriptor)
            throw error
        }
    }

    private static func failure(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
