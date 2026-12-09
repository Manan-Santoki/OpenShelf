import Foundation

/// Where results are saved when "next to the original" won't do.
///
/// Results normally go in the original's folder. Two kinds of folder are
/// never written to: another app's private storage (inside a Photos library,
/// an app's container, Mail's own folders), which a drag can point into and
/// which macOS guards with a permission prompt; and the folders OpenShelf
/// receives promised files into (see `PromisedFiles`), which are cleaned away
/// or hidden in Application Support. Results for files there go to the
/// Desktop instead, or to Downloads when the Desktop can't be written to.
enum SaveLocation {
    /// The folders involved, swappable for tests.
    struct Places: Sendable {
        var home: URL
        /// Folders of received files: results for files in them go elsewhere.
        var received: [URL]
        /// Where those results go, the first one that can be written to.
        var fallbacks: [URL]

        static var current: Places {
            Places(
                home: FileManager.default.homeDirectoryForCurrentUser,
                received: [PromisedFiles.receivingFolder, PromisedFiles.keptFolder],
                fallbacks: [URL.desktopDirectory, URL.downloadsDirectory, PromisedFiles.keptFolder]
            )
        }
    }

    /// The folder to save results in for files in `folder`: `folder` itself,
    /// unless it mustn't be written to (see the type's notes).
    static func folder(forResultsIn folder: URL, places: Places = .current, fileManager: FileManager = .default) -> URL {
        guard redirects(folder, places: places) else { return folder }
        return places.fallbacks.first { fileManager.isWritableFile(atPath: $0.path) }
            ?? places.fallbacks.last
            ?? folder
    }

    /// Whether results for files in `folder` are saved somewhere else.
    static func redirects(_ folder: URL, places: Places = .current) -> Bool {
        isAnotherAppsStorage(folder, home: places.home)
            || places.received.contains { isInside(folder, $0) }
    }

    /// Whether `url` is in another app's private storage: inside a Photos
    /// library package, an app's container or group container, or Mail's
    /// folders in Library.
    static func isAnotherAppsStorage(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let url = url.standardizedFileURL
        if url.pathComponents.contains(where: { ($0 as NSString).pathExtension.lowercased() == "photoslibrary" }) {
            return true
        }
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return ["Containers", "Group Containers", "Mail"].contains { name in
            isInside(url, library.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Whether `url` is `folder` or anything in it.
    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let folderPath = folder.standardizedFileURL.path
        return path == folderPath || path.hasPrefix(folderPath.hasSuffix("/") ? folderPath : folderPath + "/")
    }

    /// How a toast names the folder results were saved to instead ("to
    /// Desktop"), or nil when `sources` were saved next to as usual.
    static func redirectedFolderName(sources: [URL], saved: [URL], places: Places = .current) -> String? {
        guard let first = saved.first,
              sources.contains(where: { redirects($0.deletingLastPathComponent(), places: places) })
        else { return nil }
        return FileManager.default.displayName(atPath: first.deletingLastPathComponent().path)
    }
}
