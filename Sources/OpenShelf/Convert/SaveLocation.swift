import Foundation

/// Where results are saved when "next to the original" won't do.
///
/// Results normally go in the original's folder. Three kinds of folder are
/// never written to: another app's private storage (inside a Photos library,
/// an app's container, Mail's own folders), which a drag can point into and
/// which macOS guards with a permission prompt; the folders OpenShelf
/// receives promised files into (see `PromisedFiles`), which are cleaned away
/// or hidden in Application Support; and the system's folders for temporary
/// items, where a screenshot or recording is while its floating thumbnail
/// shows. Results for files there go to the Desktop instead, or to Downloads
/// when the Desktop can't be written to. A screenshot's go where macOS saves
/// screenshots, if that can be written to.
enum SaveLocation {
    /// The folders involved, swappable for tests.
    struct Places: Sendable {
        var home: URL
        /// Folders of received files: results for files in them go elsewhere.
        var received: [URL]
        /// Where those results go, the first one that can be written to.
        var fallbacks: [URL]
        /// Where macOS saves screenshots: tried first for results of one
        /// dragged from its floating thumbnail.
        var screenshots: URL?

        static var current: Places {
            Places(
                home: FileManager.default.homeDirectoryForCurrentUser,
                received: [PromisedFiles.receivingFolder, PromisedFiles.keptFolder],
                fallbacks: [URL.desktopDirectory, URL.downloadsDirectory, PromisedFiles.keptFolder],
                screenshots: ScreenshotLocation.current()
            )
        }
    }

    /// A folder picked for one batch's results (see `DropPlace`).
    struct Choice: Equatable, Sendable {
        /// The originals' folders. Only results that would go there are sent
        /// to `folder`, not files a conversion makes on the way.
        var origins: Set<String>
        var folder: URL

        /// Nil when `folder` can't or mustn't be saved to.
        init?(_ folder: URL, for sources: [URL], places: Places = .current, fileManager: FileManager = .default) {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  fileManager.isWritableFile(atPath: folder.path),
                  !SaveLocation.redirects(folder, places: places),
                  folder.standardizedFileURL.pathComponents.allSatisfy({ $0 != ".Trash" && $0 != ".Trashes" })
            else { return nil }
            self.folder = folder
            origins = Set(sources.map { $0.deletingLastPathComponent().standardizedFileURL.path })
        }
    }

    /// The choice for the batch running in this task, if any.
    @TaskLocal static var choice: Choice?

    /// The folder to save results in for files in `folder`: the one chosen for
    /// this batch, if any, or `folder` itself, unless it mustn't be written to (see the type's notes).
    static func folder(forResultsIn folder: URL, places: Places = .current, fileManager: FileManager = .default) -> URL {
        if let choice, choice.origins.contains(folder.standardizedFileURL.path) { return choice.folder }
        guard redirects(folder, places: places) else { return folder }
        let choices = (isScreenshotThumbnailFolder(folder) ? [places.screenshots].compactMap { $0 } : []) + places.fallbacks
        return choices.first { fileManager.isWritableFile(atPath: $0.path) }
            ?? places.fallbacks.last
            ?? folder
    }

    /// Whether results for files in `folder` are saved somewhere else.
    static func redirects(_ folder: URL, places: Places = .current) -> Bool {
        isAnotherAppsStorage(folder, home: places.home)
            || isTemporaryItems(folder)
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

    /// Whether `url` is in a system folder for temporary items
    /// (`/var/folders/…/T/TemporaryItems`), which is awkward to open and is
    /// cleared out. Only that folder: OpenShelf's own scratch folders are
    /// beside it, and save next to their files as usual.
    static func isTemporaryItems(_ url: URL) -> Bool {
        // `standardizedFileURL` drops "/private" only from paths that exist.
        var components = url.standardizedFileURL.pathComponents
        if components.starts(with: ["/", "private"]) { components.remove(at: 1) }
        return components.starts(with: ["/", "var", "folders"]) && components.contains("TemporaryItems")
    }

    /// Whether `url` is in the folder macOS keeps a screenshot or recording
    /// in while its floating thumbnail shows.
    static func isScreenshotThumbnailFolder(_ url: URL) -> Bool {
        isTemporaryItems(url) && url.pathComponents.contains { $0.hasPrefix("NSIRD_screencaptureui") }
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
