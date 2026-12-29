import Foundation

// MARK: - S8: Update Rollback Snapshot Manager

struct UpdateSnapshot: Codable, Equatable, Sendable {
    let version: String
    let createdAt: Date
    let appBundlePath: String
    let originalDestinationPath: String
    let executableRelativePath: String
}

enum UpdateRollbackError: Error, Equatable {
    case missingSourceApp
    case noSnapshotAvailable
    case corruptedSnapshot
}

final class UpdateRollbackManager {
    let rollbackRootURL: URL
    private let fileManager: FileManager

    init(rollbackRootURL: URL, fileManager: FileManager = .default) {
        self.rollbackRootURL = rollbackRootURL
        self.fileManager = fileManager
    }

    static func defaultManager() -> UpdateRollbackManager {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Nora/Rollback", isDirectory: true)
        return UpdateRollbackManager(rollbackRootURL: base)
    }

    private var manifestURL: URL {
        rollbackRootURL.appendingPathComponent("snapshot.json")
    }

    private var backupAppURL: URL {
        rollbackRootURL.appendingPathComponent("PreviousNora.app", isDirectory: true)
    }

    /// Saves a rollback copy of the current working app bundle before replacing it during update.
    func createSnapshot(of appURL: URL, version: String, executableRelativePath: String = "Contents/MacOS/NoraDesktop") throws -> UpdateSnapshot {
        guard fileManager.fileExists(atPath: appURL.path) else {
            throw UpdateRollbackError.missingSourceApp
        }
        try fileManager.createDirectory(at: rollbackRootURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let stagingURL = rollbackRootURL.appendingPathComponent("PreviousNora.staging.app", isDirectory: true)
        try? fileManager.removeItem(at: stagingURL)
        try fileManager.copyItem(at: appURL, to: stagingURL)

        guard fileManager.fileExists(atPath: stagingURL.appendingPathComponent(executableRelativePath).path) else {
            try? fileManager.removeItem(at: stagingURL)
            throw UpdateRollbackError.corruptedSnapshot
        }

        try? fileManager.removeItem(at: backupAppURL)
        try fileManager.moveItem(at: stagingURL, to: backupAppURL)

        let snapshot = UpdateSnapshot(
            version: version,
            createdAt: Date(),
            appBundlePath: backupAppURL.path,
            originalDestinationPath: appURL.path,
            executableRelativePath: executableRelativePath
        )
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: manifestURL, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifestURL.path)
        return snapshot
    }

    func latestSnapshot() -> UpdateSnapshot? {
        guard let data = try? Data(contentsOf: manifestURL),
              let snapshot = try? JSONDecoder().decode(UpdateSnapshot.self, from: data) else {
            return nil
        }
        let execURL = URL(fileURLWithPath: snapshot.appBundlePath).appendingPathComponent(snapshot.executableRelativePath)
        guard fileManager.fileExists(atPath: execURL.path) else {
            return nil
        }
        return snapshot
    }

    /// Atomically restores the previous working app bundle without touching user data directories.
    @discardableResult
    func rollback(to customDestination: URL? = nil) throws -> UpdateSnapshot {
        guard let snapshot = latestSnapshot() else {
            throw UpdateRollbackError.noSnapshotAvailable
        }
        let destination = customDestination ?? URL(fileURLWithPath: snapshot.originalDestinationPath)
        let backupURL = URL(fileURLWithPath: snapshot.appBundlePath)
        let stagingRestore = destination.deletingLastPathComponent()
            .appendingPathComponent(".nora-rollback-staging-\(UUID().uuidString).app", isDirectory: true)

        try fileManager.copyItem(at: backupURL, to: stagingRestore)
        guard fileManager.fileExists(atPath: stagingRestore.appendingPathComponent(snapshot.executableRelativePath).path) else {
            try? fileManager.removeItem(at: stagingRestore)
            throw UpdateRollbackError.corruptedSnapshot
        }

        if fileManager.fileExists(atPath: destination.path) {
            let displaced = destination.deletingLastPathComponent()
                .appendingPathComponent(".nora-failed-update-\(UUID().uuidString).app", isDirectory: true)
            try fileManager.moveItem(at: destination, to: displaced)
            do {
                try fileManager.moveItem(at: stagingRestore, to: destination)
                try? fileManager.removeItem(at: displaced)
            } catch {
                try? fileManager.moveItem(at: displaced, to: destination)
                try? fileManager.removeItem(at: stagingRestore)
                throw error
            }
        } else {
            try fileManager.moveItem(at: stagingRestore, to: destination)
        }
        return snapshot
    }
}
