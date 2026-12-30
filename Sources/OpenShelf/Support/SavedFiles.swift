import AppKit

/// The files one conversion or edit wrote, as they were when it finished, so
/// Undo can put exactly those in the Trash and nothing else: a file that has
/// been edited, replaced, renamed or moved since is left alone.
struct SavedFiles: Sendable {
    /// Enough to tell whether an item is still the one that was written.
    private struct Stamp: Equatable {
        var fileID: Int?
        var size: Int?
        var modified: Date?
        /// For a folder (an extracted archive), everything in it.
        var contents: Int?
    }

    private let files: [(url: URL, stamp: Stamp)]

    var isEmpty: Bool { files.isEmpty }

    /// - Parameter sources: The files these were made from. Results are always
    ///   new files, but should one ever be an original, it's never undone.
    init(_ urls: [URL], madeFrom sources: [URL]) {
        let originals = Set(sources.map(\.standardizedFileURL))
        files = urls.compactMap { url in
            guard !originals.contains(url.standardizedFileURL), let stamp = Self.stamp(of: url) else { return nil }
            return (url, stamp)
        }
    }

    struct Undone: Equatable {
        var trashed: [URL] = []
        /// Files left alone because they changed or are gone.
        var leftAlone = 0
        /// Why a file couldn't be put in the Trash.
        var failure: String?

        var toast: Toast {
            let title = switch trashed.count {
            case 0: failure == nil ? "Nothing to undo" : "Couldn’t undo"
            case 1: "Moved to Trash"
            default: "Moved \(trashed.count) files to Trash"
            }
            var subtitle = failure
            if subtitle == nil, leftAlone > 0 {
                subtitle = trashed.isEmpty ? "Changed or moved since" : "\(leftAlone) changed or moved since"
            }
            return Toast(
                systemImage: trashed.isEmpty ? "info.circle" : "trash",
                title: title,
                subtitle: subtitle ?? (trashed.count == 1 ? trashed[0].lastPathComponent : nil)
            )
        }
    }

    /// Puts the files that are still as they were written in the Trash. On a
    /// disk without one they stay: Undo never deletes anything for good.
    func undo(trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) -> Undone {
        var result = Undone()
        for file in files {
            guard Self.stamp(of: file.url) == file.stamp else {
                result.leftAlone += 1
                continue
            }
            do {
                try trash(file.url)
                result.trashed.append(file.url)
            } catch {
                result.failure = result.failure ?? error.localizedDescription
            }
        }
        return result
    }

    private static func stamp(of url: URL) -> Stamp? {
        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: url.path) else { return nil }
        let fileID = (attributes[.systemFileNumber] as? NSNumber)?.intValue
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            return Stamp(fileID: fileID, size: (attributes[.size] as? NSNumber)?.intValue, modified: attributes[.modificationDate] as? Date)
        }
        // A folder's own date changes when Finder leaves a .DS_Store in it, so
        // go by what's inside.
        var hasher = Hasher()
        let enumerator = manager.enumerator(atPath: url.path)
        while let path = enumerator?.nextObject() as? String {
            guard (path as NSString).lastPathComponent != ".DS_Store" else { continue }
            hasher.combine(path)
            guard let item = enumerator?.fileAttributes, item[.type] as? FileAttributeType != .typeDirectory else { continue }
            hasher.combine((item[.size] as? NSNumber)?.intValue)
            hasher.combine(item[.modificationDate] as? Date)
        }
        return Stamp(fileID: fileID, contents: hasher.finalize())
    }
}

/// The buttons on a "Saved" message.
@MainActor
enum SavedFilesActions {
    /// Called with the files Undo put in the Trash. Wired once at launch to
    /// take them off any shelf they were added to.
    static var onUndone: (([URL]) -> Void)?

    /// Reveal and Undo for the files just written; none when nothing was.
    /// - Parameter copied: The clipboard the files were put on too, and its
    ///   change count since: Undo empties it if they're still what's on it.
    static func buttons(for saved: [URL], madeFrom sources: [URL], copied: (to: NSPasteboard, changeCount: Int)? = nil) -> [ToastAction] {
        guard !saved.isEmpty else { return [] }
        // Off the main thread: an extracted archive can hold thousands of files.
        let files = Task.detached(priority: .userInitiated) { SavedFiles(saved, madeFrom: sources) }
        return [
            ToastAction(title: "Reveal", help: "Show in Finder") {
                // Finder can only show what's still there.
                let present = saved.filter { FileManager.default.fileExists(atPath: $0.path) }
                if present.isEmpty {
                    ToastController.shared.show(Toast(systemImage: "info.circle", title: "Moved or deleted since", subtitle: saved.count == 1 ? saved[0].lastPathComponent : nil))
                } else {
                    FileActions.reveal(present)
                    ToastController.shared.hide()
                }
            },
            ToastAction(title: "Undo", help: "Move to the Trash. The original stays.") {
                Task {
                    let undone = await Task.detached(priority: .userInitiated) { await files.value.undo() }.value
                    forget(undone.trashed, copied: copied)
                    ToastController.shared.show(undone.toast, for: .seconds(undone.leftAlone > 0 || undone.failure != nil ? 4 : 1.8))
                }
            },
        ]
    }

    /// Takes undone files off their shelf, and the clipboard if they're still
    /// on it. Internal, not private, for tests.
    static func forget(_ trashed: [URL], copied: (to: NSPasteboard, changeCount: Int)?) {
        guard !trashed.isEmpty else { return }
        onUndone?(trashed)
        if let copied, copied.to.changeCount == copied.changeCount { copied.to.clearContents() }
    }
}
