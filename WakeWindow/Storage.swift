import Foundation

/// Saves each piece of the app's state as a small JSON file in Application Support.
///
/// The files have no file protection. iOS can start the app before the phone is unlocked for the
/// first time after a restart (to bring the lock-screen banner back), and protected data can't be
/// read then: the app would take its saved plan for missing, and replace the real alarms and
/// history with defaults. Wake-up times aren't sensitive enough to risk that.
nonisolated struct Storage {
    /// Where the files are. One file per key.
    let directory: URL
    /// Versions before the files kept everything here.
    let oldDefaults: UserDefaults
    /// The file behind `oldDefaults`. It is protected, so it shows whether the old values can be
    /// read yet: `UserDefaults` itself just reports them missing.
    let oldDefaultsFile: URL

    static let standard: Storage = {
        let library = URL.libraryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.ivan.WakeWindow"
        return Storage(directory: URL.applicationSupportDirectory.appending(path: "State", directoryHint: .isDirectory),
                       oldDefaults: .standard,
                       oldDefaultsFile: library.appending(path: "Preferences/\(bundleID).plist"))
    }()

    /// False when there is saved data that can't be read yet: no files so far, and the old values
    /// are still locked. Nothing may be saved or scheduled from defaults then.
    var isReadable: Bool {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        if !files.isEmpty { return true }
        guard FileManager.default.fileExists(atPath: oldDefaultsFile.path) else { return true }
        return (try? Data(contentsOf: oldDefaultsFile)) != nil
    }

    func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = data(for: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Whether anything was saved under the key, by this version or an older one.
    func hasValue(for key: String) -> Bool {
        data(for: key) != nil
    }

    func save<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        write(data, key: key)
    }

    /// The key's file, or the value an older version left in `UserDefaults`, which is copied to a
    /// file on the way.
    private func data(for key: String) -> Data? {
        if let data = try? Data(contentsOf: file(for: key)) { return data }
        guard let old = oldDefaults.data(forKey: key) ?? oldValue(for: key) else { return nil }
        write(old, key: key)
        return old
    }

    /// Straight from the file: a process started before the first unlock may go on seeing empty
    /// `UserDefaults`.
    private func oldValue(for key: String) -> Data? {
        guard let data = try? Data(contentsOf: oldDefaultsFile),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return values[key] as? Data
    }

    private func write(_ data: Data, key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(for: key), options: [.atomic, .noFileProtection])
    }

    private func file(for key: String) -> URL {
        directory.appending(path: "\(key).json")
    }
}
