import Foundation

/// The database folder: "until first unlock" on iOS and left out of iCloud Backup. SQLite's extra files and the
/// sync metadata are created beside the database, so they take the folder's protection.
/// Not "complete unless open": SQLiteData reopens its metadata connections after the app goes to the background,
/// which a locked phone refuses, so a sync finishing in the background failed.
public enum DatabaseLocation {
    static let folder = "Database"
    static let fileName = "zanachka.sqlite"

    /// Returns the database file URL; a database left in `base` by an earlier version is moved in once, before it opens.
    public static func prepare(in base: URL, fileManager: FileManager = .default) throws -> URL {
        var dir = base.appending(path: folder, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true, attributes: protection)
        try protect(dir, fileManager)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)

        let target = dir.appending(path: fileName)
        if !fileManager.fileExists(atPath: target.path(percentEncoded: false)),
            fileManager.fileExists(atPath: base.appending(path: fileName).path(percentEncoded: false))
        {
            let names = try fileManager.contentsOfDirectory(atPath: base.path(percentEncoded: false))
                .filter { $0.hasPrefix(fileName) || $0.hasPrefix(".zanachka.metadata") }
                // The main file last: while it stays behind, the next launch moves the rest, so no WAL is stranded.
                .sorted { ($0 == fileName ? 1 : 0, $0) < ($1 == fileName ? 1 : 0, $1) }
            for name in names {
                try fileManager.moveItem(at: base.appending(path: name), to: dir.appending(path: name))
            }
        }
        // Moved files and files from an earlier protection class keep their old class until set again.
        for name in try fileManager.contentsOfDirectory(atPath: dir.path(percentEncoded: false)) {
            try protect(dir.appending(path: name), fileManager)
        }
        return target
    }

    private static var protection: [FileAttributeKey: Any]? {
        #if os(iOS)
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
            nil
        #endif
    }

    private static func protect(_ url: URL, _ fileManager: FileManager) throws {
        guard let protection else { return }
        try fileManager.setAttributes(protection, ofItemAtPath: url.path(percentEncoded: false))
    }
}
