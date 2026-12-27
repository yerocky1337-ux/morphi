import Foundation

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }

func assertPrivate(_ url: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}

let previousMask = umask(0)
defer { umask(previousMask) }
let (temporary, handle) = try PrivateSecretsFile.makeTemporaryFile(in: directory)
try assertPrivate(temporary)
let attributes = try FileManager.default.attributesOfItem(atPath: temporary.path)
precondition((attributes[.size] as? NSNumber)?.intValue == 0)
try handle.close()
try FileManager.default.removeItem(at: temporary)

let destination = directory.appendingPathComponent("secrets.json")
for fixture in [Data("{}".utf8), Data("{\"fixture\":{}}".utf8)] {
    try PrivateSecretsFile.replace(fixture, at: destination)
    try assertPrivate(destination)
    let stored = try Data(contentsOf: destination)
    precondition(stored == fixture)
}
let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
precondition(contents == ["secrets.json"])
print("PASS: private permissions at creation and after atomic replacement")

let newDestination = directory.appendingPathComponent("missing.json")
let initiallyMissing = try PrivateSecretsFile.read(at: newDestination)
precondition(initiallyMissing.isEmpty)
try PrivateSecretsFile.update(at: newDestination) { $0["fixture"] = [:] }
let initialized = try PrivateSecretsFile.read(at: newDestination)
precondition(initialized == ["fixture": [:]])

for invalid in [Data(), Data("{".utf8)] {
    try PrivateSecretsFile.replace(invalid, at: destination)
    do {
        try PrivateSecretsFile.update(at: destination) { _ in
            preconditionFailure("A damaged file must not enter the mutation")
        }
        preconditionFailure("A damaged file must raise a decoding error")
    } catch is DecodingError {
        let stored = try Data(contentsOf: destination)
        precondition(stored == invalid)
        try assertPrivate(destination)
    }
}
print("PASS: missing storage initializes and corrupt or empty storage stays intact")

let restrictive = directory.appendingPathComponent("restrictive.json")
umask(0o777)
defer { umask(0) }
try PrivateSecretsFile.replace(Data("{}".utf8), at: restrictive)
try assertPrivate(restrictive)
print("PASS: published file is 0600 even with a more restrictive umask")
