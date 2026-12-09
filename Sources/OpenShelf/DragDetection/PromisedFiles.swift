import AppKit
import UniformTypeIdentifiers

/// What a drag pasteboard carries, as far as the wheels and shelves care.
enum DraggedContent: Equatable {
    /// Files already on disk (Finder, the Desktop, a shelf).
    case fileURLs
    /// Files another app (Photos, Mail, Safari) promises to write once
    /// they're dropped, instead of putting their URLs on the pasteboard.
    case filePromises
    case none

    /// A pasteboard with both file URLs and promises counts as file URLs, as
    /// it always did.
    init(types: [NSPasteboard.PasteboardType]) {
        if types.contains(.fileURL) {
            self = .fileURLs
        } else if types.contains(where: PromisedFiles.promiseTypes.contains) {
            self = .filePromises
        } else {
            self = .none
        }
    }
}

/// Files that Photos, Mail, Safari and other apps only promise during a drag.
///
/// Until the drop, all that's known about them is their types, so the wheel
/// is built from placeholder URLs with matching extensions ("File 1.heic"),
/// which name files that never exist. At the drop the promises are kept and
/// the files written into a folder of their own under Application Support;
/// the wedge then runs on those. A wedge chosen with Return before the drop
/// waits for the drop, which the wheel catches anyway.
///
/// Received files have no "next to the original", so conversion and tool
/// results written beside them are moved to the Desktop, and the received
/// files are deleted once no batch or editor could still be reading them (and
/// at launch). Files put on a shelf or given to an action are moved to a
/// folder that's kept instead, like files a shortcut adds to a shelf.
@MainActor
final class PromisedFiles {
    static let shared = PromisedFiles()

    /// The pasteboard types promises arrive as: today's kind
    /// (`com.apple.NSFilePromiseItemMetaData` and the promised files' content
    /// types) and the older "files promise" kind.
    nonisolated static let promiseTypes: [NSPasteboard.PasteboardType] =
        NSFilePromiseReceiver.readableDraggedTypes.map(NSPasteboard.PasteboardType.init(rawValue:))

    /// Where promised files are written, one folder per drop.
    nonisolated static var receivingFolder: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("OpenShelf", isDirectory: true)
            .appendingPathComponent("Promised", isDirectory: true)
    }

    /// Where received files go to outlast the cleanup: on a shelf, on the
    /// clipboard, AirDropped.
    nonisolated static var keptFolder: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("OpenShelf", isDirectory: true)
            .appendingPathComponent("From Other Apps", isDirectory: true)
    }

    /// Where results made from received files are saved.
    nonisolated static var outputFolder: URL { URL.desktopDirectory }
    /// `outputFolder` as a toast names it: "Saved · to Desktop".
    nonisolated static let outputFolderName = "Desktop"

    /// Placeholders live here in name only; nothing is ever written to it.
    private nonisolated static var placeholderFolder: URL {
        receivingFolder.appendingPathComponent(".placeholders", isDirectory: true)
    }

    /// How long a delivery may take before its progress toast shows, so a
    /// quick one doesn't flash it.
    private static let progressDelay: Duration = .milliseconds(300)
    /// How long after a drag ends a wedge chosen with Return keeps waiting for
    /// the drop, which can arrive just after the button comes up.
    private static let dropGrace: Duration = .seconds(1)

    private struct Receipt {
        let folder: URL
        let task: Task<[URL], any Error>
        /// Set once a wedge is waiting for these files.
        var isAwaited = false
    }

    /// Drops being received, by the drag pasteboard's change count, which the
    /// placeholders carry too.
    private var receipts: [Int: Receipt] = [:]
    private var dragEndedAt: ContinuousClock.Instant?
    /// Set at launch; until then (and in tests) nothing is deleted.
    private var isStarted = false
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Clears out files received before the last quit.
    func start() {
        isStarted = true
        discardIfUnused()
    }

    // MARK: Placeholders

    /// The files on a drag pasteboard: their URLs when it has any, else
    /// placeholders for the files it promises.
    static func draggedFiles(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard urls.isEmpty, DraggedContent(types: pasteboard.types ?? []) != .none else { return urls }
        let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        // One file per receiver, unless an older-style promise lists several.
        let fileTypes = receivers.flatMap { $0.fileTypes.isEmpty ? [""] : $0.fileTypes }
        return placeholders(forFileTypes: fileTypes, drag: pasteboard.changeCount)
    }

    /// Placeholder URLs for promised files of `fileTypes` (UTIs, or
    /// extensions from older apps), naming the drag they came from.
    nonisolated static func placeholders(forFileTypes fileTypes: [String], drag: Int) -> [URL] {
        let folder = placeholderFolder.appendingPathComponent(String(drag), isDirectory: true)
        return fileTypes.enumerated().map { index, fileType in
            let file = folder.appendingPathComponent("File \(index + 1)")
            return pathExtension(forFileType: fileType).map(file.appendingPathExtension) ?? file
        }
    }

    /// The extension for a promised file's type: "public.jpeg" is "jpeg";
    /// an extension is itself.
    nonisolated static func pathExtension(forFileType fileType: String) -> String? {
        let fileType = fileType.trimmingCharacters(in: CharacterSet(charactersIn: "'. "))
        guard !fileType.isEmpty else { return nil }
        if let type = UTType(fileType), !type.isDynamic, let ext = type.preferredFilenameExtension {
            return ext
        }
        if let type = UTType(filenameExtension: fileType), !type.isDynamic {
            return fileType.lowercased()
        }
        return nil
    }

    nonisolated static func isPlaceholder(_ url: URL) -> Bool {
        url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == placeholderFolder.standardizedFileURL
    }

    nonisolated static func arePlaceholders(_ urls: [URL]) -> Bool {
        !urls.isEmpty && urls.allSatisfy(isPlaceholder)
    }

    /// The drag `placeholders` stand for, or nil if they aren't placeholders.
    nonisolated static func drag(ofPlaceholders placeholders: [URL]) -> Int? {
        guard arePlaceholders(placeholders) else { return nil }
        let drags = Set(placeholders.map { Int($0.deletingLastPathComponent().lastPathComponent) })
        guard drags.count == 1, let drag = drags.first else { return nil }
        return drag
    }

    // MARK: Receiving

    /// Starts receiving the files promised on a drop's pasteboard into a new
    /// folder. Must be called from `performDragOperation`: AppKit only lets
    /// promises be kept during a drop (it raises otherwise), which is why a
    /// wedge chosen with Return waits for the drop the wheel catches. A
    /// second call for the same drop does nothing.
    func receive(from pasteboard: NSPasteboard) {
        let drag = pasteboard.changeCount
        guard receipts[drag] == nil else { return }
        // A drop on More or Back keeps its files for a wedge clicked later;
        // a new drop means that wheel has closed.
        for (key, receipt) in receipts where !receipt.isAwaited {
            receipt.task.cancel()
            receipts[key] = nil
        }
        let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        let collector = PromiseCollector(expected: receivers.reduce(0) { $0 + max($1.fileTypes.count, 1) })
        let folder = Self.receivingFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for receiver in receivers {
                receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { url, error in
                    collector.received(url, error: error)
                }
            }
        } catch {
            collector.fail(error)
        }
        receipts[drag] = Receipt(folder: folder, task: Task { try await collector.result() })
    }

    /// The button came up on the drag that opened the wheel.
    func dragDidEnd() {
        dragEndedAt = .now
    }

    /// The received files `placeholders` stand for, once they've all arrived.
    /// If the drop hasn't come yet (a wedge was chosen with Return), waits
    /// for it, unless the drag ends without one.
    func files(for placeholders: [URL]) async throws -> [URL] {
        guard let drag = Self.drag(ofPlaceholders: placeholders) else { throw PromisedFileError.nothingPromised }
        let started = ContinuousClock.now
        while receipts[drag] == nil {
            try Task.checkCancellation()
            if let ended = dragEndedAt, ended > started, ContinuousClock.now - ended > Self.dropGrace {
                throw PromisedFileError.notDropped
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        receipts[drag]?.isAwaited = true
        guard let task = receipts[drag]?.task else { throw PromisedFileError.notDropped }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Waits for the files `placeholders` stand for, with a progress toast
    /// (whose × cancels) if they take a moment: an iCloud original, a large
    /// attachment. Then hands them to `body`, which must start using them
    /// before it returns (queue a batch, open an editor, move them), since
    /// they may be cleaned away from then on. If they don't arrive, says so
    /// in a toast instead.
    func deliver(_ placeholders: [URL], near location: NSPoint, to body: ([URL]) -> Void) async {
        // The app dragged from is still frontmost: "Getting files from Photos".
        let frontmost = NSWorkspace.shared.frontmostApplication
        let source = frontmost == .current ? nil : frontmost?.localizedName
        let waiting = Task { try await files(for: placeholders) }
        let progress = Task {
            try await Task.sleep(for: Self.progressDelay)
            let title = source.map { "Getting files from \($0)" } ?? "Getting files"
            ToastController.shared.showProgress(Toast(systemImage: "arrow.down.doc", title: title, progress: .indeterminate), near: location) {
                waiting.cancel()
            }
        }
        let result = await waiting.result
        progress.cancel()
        let showedProgress = (try? await progress.value) != nil
        if let drag = Self.drag(ofPlaceholders: placeholders) {
            receipts[drag] = nil
        }
        switch result {
        case .success(let urls):
            if showedProgress { ToastController.shared.hide() }
            // Nothing awaits between here and `body`, so the files can't be
            // cleaned away before it starts on them. (Read QR reads them in a
            // task of its own; the next cleanup comes after a batch or an
            // editor closes, long after.)
            body(urls)
        case .failure(let error):
            discardIfUnused()
            if error is CancellationError {
                ToastController.shared.show(Toast(systemImage: "xmark", title: "Cancelled"), near: location)
            } else {
                ToastController.shared.show(
                    Toast(systemImage: "exclamationmark.triangle", title: "Couldn’t get the files", subtitle: error.localizedDescription),
                    near: location,
                    for: .seconds(4)
                )
            }
        }
    }

    // MARK: Afterwards

    /// Moves received files to `keptFolder`, so they outlast the cleanup.
    func keep(_ urls: [URL]) -> [URL] {
        Self.move(urls, receivedIn: Self.receivingFolder, into: Self.keptFolder)
    }

    /// Deletes received files, unless a batch or an editor could still be
    /// reading them or a drop is still arriving.
    func discardIfUnused() {
        guard isStarted, !ConversionRunner.shared.isBusy, !EditorWindowController.hasOpenEditors else { return }
        Self.removeReceived(in: Self.receivingFolder, except: Set(receipts.values.map(\.folder)))
    }

    /// Whether `url` is in (or is) a folder under `root`.
    nonisolated static func isReceived(_ url: URL, root: URL = receivingFolder) -> Bool {
        let rootPath = root.standardizedFileURL.path
        return url.standardizedFileURL.path.hasPrefix(rootPath + "/")
    }

    /// Moves results that were written next to received files (anything
    /// under `root`) to `destination`, never overwriting; others are left
    /// alone. Returns where each one is now.
    nonisolated static func relocateOutputs(
        _ outputs: [URL],
        from root: URL = receivingFolder,
        to destination: URL = outputFolder,
        fileManager: FileManager = .default
    ) throws -> [URL] {
        guard outputs.contains(where: { isReceived($0, root: root) }) else { return outputs }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        return try outputs.map { output in
            guard isReceived(output, root: root) else { return output }
            let (baseName, pathExtension) = splitName(output.lastPathComponent)
            let target = OutputNaming.uniqueURL(in: destination, baseName: baseName, pathExtension: pathExtension, fileManager: fileManager)
            try fileManager.moveItem(at: output, to: target)
            return target
        }
    }

    /// "Photo.tar.gz" is "Photo" and "tar.gz"; a folder has no extension.
    nonisolated static func splitName(_ name: String) -> (baseName: String, pathExtension: String?) {
        if name.lowercased().hasSuffix(".tar.gz"), name.count > 7 {
            return (String(name.dropLast(7)), String(name.suffix(6)))
        }
        let url = URL(fileURLWithPath: name)
        let ext = url.pathExtension
        return ext.isEmpty ? (name, nil) : (url.deletingPathExtension().lastPathComponent, ext)
    }

    /// Moves each file under `root` to the same-named folder under `kept`.
    /// One that can't be moved stays where it is.
    nonisolated static func move(_ urls: [URL], receivedIn root: URL, into kept: URL, fileManager: FileManager = .default) -> [URL] {
        urls.map { url in
            guard isReceived(url, root: root) else { return url }
            let folder = kept.appendingPathComponent(url.deletingLastPathComponent().lastPathComponent, isDirectory: true)
            let target = folder.appendingPathComponent(url.lastPathComponent)
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                try fileManager.moveItem(at: url, to: target)
                return target
            } catch {
                return url
            }
        }
    }

    /// Deletes everything in `root` but the folders in `kept`.
    nonisolated static func removeReceived(in root: URL, except kept: Set<URL>, fileManager: FileManager = .default) {
        let keptPaths = Set(kept.map(\.standardizedFileURL.path))
        let contents = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for url in contents where !keptPaths.contains(url.standardizedFileURL.path) {
            try? fileManager.removeItem(at: url)
        }
    }
}

enum PromisedFileError: LocalizedError, Equatable {
    /// The drag promised no files after all.
    case nothingPromised
    /// The drag ended without being dropped where the files could be received.
    case notDropped
    /// Every promised file failed to arrive, without saying why.
    case notDelivered

    var errorDescription: String? {
        switch self {
        case .nothingPromised: "The drag didn’t include any files."
        case .notDropped: "The files weren’t dropped on the wheel."
        case .notDelivered: "The app didn’t send the files."
        }
    }
}

/// Gathers the files a drop's promises deliver, one callback each, on the
/// promise queue. Finishes with every file that arrived, or with the first
/// error if none did. Internal, not private, for tests.
final class PromiseCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: Int
    private var urls: [URL] = []
    private var firstError: (any Error)?
    private var outcome: Result<[URL], any Error>?
    private var continuation: CheckedContinuation<[URL], any Error>?

    init(expected: Int) {
        remaining = expected
        if expected <= 0 { outcome = .failure(PromisedFileError.nothingPromised) }
    }

    func received(_ url: URL, error: (any Error)?) {
        lock.withLock {
            guard outcome == nil else { return }
            if let error {
                if firstError == nil { firstError = error }
            } else {
                urls.append(url)
            }
            remaining -= 1
            if remaining <= 0 {
                finish(urls.isEmpty ? .failure(firstError ?? PromisedFileError.notDelivered) : .success(urls))
            }
        }
    }

    func fail(_ error: any Error) {
        lock.withLock {
            guard outcome == nil else { return }
            finish(.failure(error))
        }
    }

    func cancel() {
        fail(CancellationError())
    }

    func result() async throws -> [URL] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    if let outcome {
                        continuation.resume(with: outcome)
                    } else {
                        self.continuation = continuation
                    }
                }
            }
        } onCancel: {
            cancel()
        }
    }

    /// Call with the lock held.
    private func finish(_ result: Result<[URL], any Error>) {
        outcome = result
        continuation?.resume(with: result)
        continuation = nil
    }
}
