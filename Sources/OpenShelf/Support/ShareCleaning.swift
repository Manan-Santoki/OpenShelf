import AppKit

/// Settings → Output's "Remove metadata when sharing": Share gets temporary
/// copies of images without their camera, date, location and captions, never
/// the originals. Other files are shared as they are.
enum ShareCleaning {
    /// Why nothing was shared: an image that couldn't be cleaned.
    struct Failure: Error, Equatable {
        let file: String
    }

    /// Where the copies are, one folder per share.
    static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("OpenShelf Shared", isDirectory: true)
    }

    /// How long copies are kept. A share service reads them after its window
    /// opens, and nothing says when it's done, so they're cleared out later.
    static let lifetime: TimeInterval = 24 * 60 * 60
    /// How long cleaning may take before its progress toast shows.
    private static let progressDelay: Duration = .milliseconds(300)

    /// What to hand the share picker for `urls`: themselves, unless images
    /// are to be cleaned first. Nil when they can't all be (a toast says so)
    /// or the person cancelled: then nothing is shared.
    @MainActor
    static func files(toShare urls: [URL], removesMetadata: Bool = Preferences.shared.removesMetadataWhenSharing) async -> [URL]? {
        guard removesMetadata else { return urls }
        let toasts = ToastController.shared
        let cleaning = Task.detached(priority: .userInitiated) { try clean(urls) }
        let progress = Task {
            try await Task.sleep(for: progressDelay)
            toasts.showProgress(Toast(systemImage: "tag.slash", title: "Removing metadata", progress: .indeterminate)) {
                cleaning.cancel()
            }
        }
        let result = await withTaskCancellationHandler {
            await cleaning.result
        } onCancel: {
            cleaning.cancel()
        }
        progress.cancel()
        let showedProgress = (try? await progress.value) != nil

        switch result {
        case .success(let files):
            if showedProgress { toasts.hide() }
            return files
        case .failure(let failure as Failure):
            toasts.show(toast(for: failure, sharing: urls.count), for: .seconds(4))
            return nil
        case .failure:
            if showedProgress { toasts.hide() }
            return nil
        }
    }

    /// `urls` with each image swapped for a clean copy in a new folder in
    /// `root`, under its own name. One that has nothing to remove is copied
    /// too, without what Finder keeps beside a file (comments, where it was
    /// downloaded from). Throws `Failure`, leaving no copies, if any image
    /// can't be cleaned.
    static func clean(_ urls: [URL], in root: URL = folder) throws -> [URL] {
        sweep(root)
        let fileManager = FileManager.default
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            return try urls.map { url in
                try Task.checkCancellation()
                guard FileKind(url: url) == .image else { return url }
                do {
                    try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                    return try autoreleasepool {
                        try MetadataStripper.cleanCopy(of: url, in: folder) ?? plainCopy(of: url, in: folder)
                    }
                } catch {
                    throw Failure(file: url.lastPathComponent)
                }
            }
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
    }

    /// The file's contents alone, without its extended attributes.
    private static func plainCopy(of url: URL, in folder: URL) throws -> URL {
        let copy = OutputNaming.uniqueURL(
            in: folder,
            baseName: url.deletingPathExtension().lastPathComponent,
            pathExtension: url.pathExtension.isEmpty ? nil : url.pathExtension
        )
        guard copyfile(url.path, copy.path, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
            throw EditableImageError.unwritable(copy)
        }
        return copy
    }

    /// Deletes copies made more than `lifetime` ago.
    static func sweep(_ root: URL = folder, now: Date = Date()) {
        let fileManager = FileManager.default
        let folders = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in folders {
            guard let made = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  now.timeIntervalSince(made) > lifetime
            else { continue }
            try? fileManager.removeItem(at: folder)
        }
    }

    static func toast(for failure: Failure, sharing count: Int) -> Toast {
        Toast(
            systemImage: "exclamationmark.triangle",
            title: "Couldn’t remove metadata",
            // Short enough for the toast's one line.
            subtitle: count == 1 ? "“\(failure.file)” wasn’t shared" : "Nothing shared: “\(failure.file)”"
        )
    }
}
