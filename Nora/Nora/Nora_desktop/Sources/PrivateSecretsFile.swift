import Foundation
import Darwin

enum PrivateSecretsFile {
    typealias Contents = [String: [String: String]]

    static func read(at url: URL) throws -> Contents {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [:]
        }
        return try JSONDecoder().decode(Contents.self, from: data)
    }

    static func update(at url: URL, _ mutate: (inout Contents) -> Void) throws {
        var contents = try read(at: url)
        mutate(&contents)
        try replace(JSONEncoder().encode(contents), at: url)
    }

    static func makeTemporaryFile(in directory: URL) throws -> (URL, FileHandle) {
        let temporary = directory.appendingPathComponent(".secrets-\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw posixError() }
        return (temporary, FileHandle(fileDescriptor: descriptor, closeOnDealloc: true))
    }

    static func replace(_ data: Data, at destination: URL) throws {
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let (temporary, handle) = try makeTemporaryFile(in: directory)
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: temporary)
        }
        try handle.write(contentsOf: data)
        guard fchmod(handle.fileDescriptor, 0o600) == 0 else { throw posixError() }
        try handle.synchronize()
        try handle.close()
        guard rename(temporary.path, destination.path) == 0 else { throw posixError() }
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
