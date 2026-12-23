import Foundation
import Testing
@testable import WakeWindow

struct StorageTests {
    /// A storage in its own temporary folder, with its own old `UserDefaults`.
    static func temporary(old: [String: Data] = [:]) throws -> Storage {
        let folder = URL.temporaryDirectory.appending(path: "storage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let oldFile = folder.appending(path: "old.plist")
        if !old.isEmpty {
            try PropertyListSerialization.data(fromPropertyList: old, format: .binary, options: 0).write(to: oldFile)
        }
        return Storage(directory: folder.appending(path: "State"),
                       oldDefaults: UserDefaults(suiteName: "empty-\(UUID().uuidString)")!,
                       oldDefaultsFile: oldFile)
    }

    @Test func aSavedValueComesBack() throws {
        let storage = try Self.temporary()
        #expect(storage.load(WakePlan.self, key: "plan") == nil)
        let plan = Fixture.plan(hour: 6, minute: 45)
        storage.save(plan, key: "plan")
        #expect(storage.load(WakePlan.self, key: "plan") == plan)
    }

    @Test func valuesFromOlderVersionsAreCopied() throws {
        let plan = Fixture.plan(hour: 6)
        let storage = try Self.temporary(old: ["plan": JSONEncoder().encode(plan)])
        #expect(storage.isReadable)
        #expect(storage.load(WakePlan.self, key: "plan") == plan)
        // From now on the file counts, not the old value.
        try FileManager.default.removeItem(at: storage.oldDefaultsFile)
        #expect(storage.load(WakePlan.self, key: "plan") == plan)
    }

    @Test func aNewInstallIsReadable() throws {
        #expect(try Self.temporary().isReadable)
    }

    /// Before the first unlock the old values exist but can't be opened. Unreadable permissions
    /// stand in for the lock.
    @Test @MainActor func lockedOldValuesAreNotTakenForMissing() async throws {
        let plan = Fixture.plan(hour: 6)
        let storage = try Self.temporary(old: ["plan": JSONEncoder().encode(plan)])
        let path = storage.oldDefaultsFile.path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        #expect(!storage.isReadable)

        let model = WakeModel(storage: storage)
        #expect(!model.isLoaded)
        model.plan.wakeHour = 9   // nothing may be saved over the real plan
        await model.syncAlarms()
        #expect(!FileManager.default.fileExists(atPath: storage.directory.path))

        // Unlocked: the next sync reads the real plan.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        await model.syncAlarms()
        #expect(model.isLoaded)
        #expect(model.plan == plan)
    }
}
