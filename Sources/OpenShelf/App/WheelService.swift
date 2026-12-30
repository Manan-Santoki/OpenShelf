import AppKit

/// The "Open OpenShelf Wheel" item macOS puts in Finder's right-click menu and
/// in other apps' Services menus. It's declared in Info.plist's NSServices,
/// and macOS opens OpenShelf when it isn't running.
///
/// Any app can send a service request, so this only opens a wheel: nothing
/// happens to the files until someone picks a wedge.
@MainActor
final class WheelService: NSObject {
    private let openWheel: ([URL]) -> Void

    init(openWheel: @escaping ([URL]) -> Void) {
        self.openWheel = openWheel
    }

    /// The service's message, `openWheel:userData:error:` (NSMessage in
    /// Info.plist, which macOS completes with the last two parts).
    @objc(openWheel:userData:error:)
    func openWheel(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        // The pasteboard is only good until this returns, so read it now.
        let urls = Self.files(on: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "OpenShelf didn't get any files it can open."
            return
        }
        // The app that sent the files waits for this to return. The wheel
        // opens after that, and after the launch has finished if this began it.
        Task { openWheel(urls) }
    }

    /// The files and folders on a service's pasteboard, in order and once
    /// each. Web links, text and files that no longer exist are left out.
    /// Reading them as URLs also takes up any access to the files that the
    /// sending app passes along with them.
    static func files(on pasteboard: NSPasteboard) -> [URL] {
        existingFiles(in: pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
    }

    /// The files and folders among `urls` that exist, in order and once each.
    static func existingFiles(in urls: [URL]) -> [URL] {
        var seen: Set<URL> = []
        return urls.compactMap { url in
            // Finder can name a file by its ID (file:///.file/id=…).
            let file = ((url as NSURL).filePathURL ?? url).standardizedFileURL
            guard file.isFileURL, FileManager.default.fileExists(atPath: file.path), seen.insert(file).inserted else { return nil }
            return file
        }
    }
}
