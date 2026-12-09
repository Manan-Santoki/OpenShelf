import AppKit
import UniformTypeIdentifiers

/// What a drag carries, as far as the wheels and shelves care.
enum DraggedFiles: Equatable {
    /// Files on disk to use where they are (Finder, the Desktop, a shelf).
    case urls([URL])
    /// Files another app promises to write once they're dropped, by type.
    case promised(fileTypes: [String])
    case none

    /// - Parameters:
    ///   - types: Every type on the drag pasteboard.
    ///   - fileURLs: The file URLs on it.
    ///   - promisedFileTypes: The types of the files its promises decode to.
    ///   - home: The home folder, under which other apps keep their storage.
    static func classify(
        types: [NSPasteboard.PasteboardType],
        fileURLs: [URL],
        promisedFileTypes: [String],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> DraggedFiles {
        let hasPromises = types.contains(where: PromisedFiles.promiseTypes.contains)
        // Photos and Mail also put a URL to their own copy on the pasteboard:
        // a reduced-size derivative inside the Photos library, or a file in
        // Mail's container. Using it would read (and save next to) another
        // app's private storage, so the promise is kept instead. A file URL
        // from anywhere else, or without a promise, is used as it always was.
        if !fileURLs.isEmpty, !(hasPromises && fileURLs.contains { SaveLocation.isAnotherAppsStorage($0, home: home) }) {
            return .urls(fileURLs)
        }
        // A promise of only a link or some text (a Safari address-bar or
        // text drag) isn't a file to convert.
        guard hasPromises, promisedFileTypes.contains(where: PromisedFiles.isReceivable(fileType:)) else { return .none }
        return .promised(fileTypes: promisedFileTypes)
    }
}

/// Files that Photos, Mail, Safari and other apps promise during a drag.
///
/// Until the drop, all that's known about them is their types, so the wheel
/// is built from placeholder URLs with matching extensions ("File 1.heic"),
/// which name files that never exist. At the drop the promises are kept and
/// the files written into a folder of their own under Application Support;
/// the wedge then runs on those. A wedge chosen with Return before the drop
/// waits for the drop, which the wheel catches anyway.
///
/// Received files have no folder of their own to save next to, so results go
/// to the Desktop (`SaveLocation`). A received folder is deleted once nothing
/// that was given its files (a batch, an editor, Read QR) still holds them,
/// and at launch. Files put on a shelf or given to an action are moved to a
/// folder that's kept instead, swept at launch once no shelf holds them.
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
    /// How long a kept file nobody's shelf holds survives relaunches, so a
    /// copy on the clipboard can still be pasted after a quick restart.
    private static let keptFileLifetime: TimeInterval = 24 * 60 * 60

    private struct Receipt {
        let folder: URL
        let task: Task<PromiseCollector.Delivery, any Error>
    }

    /// Drops being received, by the drag pasteboard's change count, which the
    /// placeholders carry too.
    private var receipts: [Int: Receipt] = [:]
    /// Drags whose files a wedge or shelf is waiting for. Unclaimed receipts
    /// (a drop on More, then Esc) are let go when the wheel closes.
    private var claims: Set<Int> = []
    /// Received files given to a batch, editor or Read QR, with how many of
    /// them hold each; their folders stay until every one has let go.
    private var holds: [String: Int] = [:]
    private var dragEndedAt: ContinuousClock.Instant?
    /// Set at launch; until then (and in tests) nothing is deleted.
    private var isStarted = false
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Clears out files received before the last quit, and kept files that
    /// no shelf holds any more.
    /// - Parameter shelved: Every file on the restored shelves.
    func start(shelved: [URL]) {
        isStarted = true
        discardIfUnused()
        Self.sweepKept(in: Self.keptFolder, sparing: shelved, before: Date(timeIntervalSinceNow: -Self.keptFileLifetime))
    }

    // MARK: Reading a drag

    /// The files on a drag pasteboard: their URLs, or placeholders for the
    /// files it promises (see `DraggedFiles.classify`); none for anything else.
    static func draggedFiles(on pasteboard: NSPasteboard) -> [URL] {
        let types = pasteboard.types ?? []
        // Most drags are text, links or images: nothing to read.
        guard types.contains(.fileURL) || types.contains(where: promiseTypes.contains) else { return [] }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let receivers = types.contains(where: promiseTypes.contains)
            ? pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
            : []
        // One file per receiver, unless an older-style promise lists several.
        let fileTypes = receivers.flatMap { $0.fileTypes.isEmpty ? [""] : $0.fileTypes }
        switch DraggedFiles.classify(types: types, fileURLs: urls, promisedFileTypes: fileTypes) {
        case .urls(let urls): return urls
        case .promised(let fileTypes): return placeholders(forFileTypes: fileTypes, drag: pasteboard.changeCount)
        case .none: return []
        }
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
        guard let type = type(of: fileType) else { return nil }
        return UTType(fileType) == nil ? cleaned(fileType).lowercased() : type.preferredFilenameExtension
    }

    /// Whether a promised file of this type is one to convert or keep: not a
    /// link or a snippet of plain text. A type nobody knows might be anything.
    nonisolated static func isReceivable(fileType: String) -> Bool {
        guard let type = type(of: fileType) else { return true }
        let notFiles: [UTType] = [.url, .internetLocation, .plainText, UTType("com.apple.finder.clipping")].compactMap { $0 }
        return !notFiles.contains { type.conforms(to: $0) }
    }

    private nonisolated static func type(of fileType: String) -> UTType? {
        let fileType = cleaned(fileType)
        guard !fileType.isEmpty else { return nil }
        if let type = UTType(fileType), !type.isDynamic { return type }
        if let type = UTType(filenameExtension: fileType), !type.isDynamic { return type }
        return nil
    }

    /// Older apps quote HFS types ("'JPEG'") or lead with a dot.
    private nonisolated static func cleaned(_ fileType: String) -> String {
        fileType.trimmingCharacters(in: CharacterSet(charactersIn: "'. "))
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
        dropUnclaimedReceipts()
        let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        let collector = PromiseCollector()
        let folder = Self.receivingFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            collector.expect(Self.startReceiving(receivers, into: folder, on: queue, reader: collector.reader))
        } catch {
            collector.fail(error)
        }
        receipts[drag] = Receipt(folder: folder, task: Task { try await collector.result() })
    }

    /// Asks each receiver for its files. Nonisolated so that `reader`, which
    /// AppKit calls on `queue`, isn't bound to the main actor (Swift would
    /// stop the app when it's called there). Returns how many files the
    /// promises name, which older-style ones may not keep to.
    private nonisolated static func startReceiving(
        _ receivers: [NSFilePromiseReceiver],
        into folder: URL,
        on queue: OperationQueue,
        reader: @escaping @Sendable (URL, (any Error)?) -> Void
    ) -> Int {
        var count = 0
        for receiver in receivers {
            receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue, reader: reader)
            // Only known once receiving has started.
            count += receiver.fileNames.isEmpty ? max(receiver.fileTypes.count, 1) : receiver.fileNames.count
        }
        return count
    }

    /// Notes that a wedge or shelf will use the files `placeholders` stand
    /// for, so closing the wheel doesn't let them go.
    func claim(_ placeholders: [URL]) {
        if let drag = Self.drag(ofPlaceholders: placeholders) { claims.insert(drag) }
    }

    /// The wheel closed. Once whatever it ran has claimed its files (in the
    /// same turn of the run loop), lets go of drops nothing claimed: one on
    /// More or Back that was closed with Esc.
    func wheelDidClose() {
        Task { self.dropUnclaimedReceipts() }
    }

    private func dropUnclaimedReceipts() {
        for (drag, receipt) in receipts where !claims.contains(drag) {
            receipt.task.cancel()
            receipts[drag] = nil
        }
        discardIfUnused()
    }

    /// The button came up on the drag that opened the wheel.
    func dragDidEnd() {
        dragEndedAt = .now
    }

    /// The received files `placeholders` stand for, once they've arrived. If
    /// the drop hasn't come yet (a wedge was chosen with Return), waits for
    /// it, unless the drag ends without one.
    func files(for placeholders: [URL]) async throws -> PromiseCollector.Delivery {
        guard let drag = Self.drag(ofPlaceholders: placeholders) else { throw PromisedFileError.nothingPromised }
        let started = ContinuousClock.now
        while receipts[drag] == nil {
            try Task.checkCancellation()
            if let ended = dragEndedAt, ended > started, ContinuousClock.now - ended > Self.dropGrace {
                throw PromisedFileError.notDropped
            }
            try await Task.sleep(for: .milliseconds(50))
        }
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
    /// before it returns (queue a batch, open an editor, keep them); files
    /// nothing holds are cleaned away right after. If they don't arrive,
    /// says so plainly instead.
    func deliver(_ placeholders: [URL], near location: NSPoint, to body: @escaping ([URL]) -> Void) {
        claim(placeholders)
        // The app dragged from is still frontmost: "Getting photos from Photos".
        let frontmost = NSWorkspace.shared.frontmostApplication
        let source = frontmost == .current ? nil : frontmost?.localizedName
        let noun = Self.noun(for: placeholders)
        Task {
            let waiting = Task { try await files(for: placeholders) }
            let progress = Task {
                try await Task.sleep(for: Self.progressDelay)
                let title = source.map { "Getting \(noun.plural) from \($0)" } ?? "Getting \(noun.plural)"
                ToastController.shared.showProgress(Toast(systemImage: "arrow.down.doc", title: title, progress: .indeterminate), near: location) {
                    waiting.cancel()
                }
            }
            let result = await waiting.result
            progress.cancel()
            let showedProgress = (try? await progress.value) != nil

            switch result {
            case .success(let delivery):
                if delivery.missing > 0 {
                    let total = delivery.urls.count + delivery.missing
                    ToastController.shared.show(
                        Toast(
                            systemImage: "exclamationmark.triangle",
                            title: "Only \(delivery.urls.count) of \(total) \(noun.plural) arrived",
                            subtitle: "\(source ?? "The app") didn’t hand over the rest"
                        ),
                        near: location,
                        for: .seconds(3)
                    )
                    // Long enough to read before the job's own toast replaces it.
                    try? await Task.sleep(for: .seconds(1.5))
                } else if showedProgress {
                    ToastController.shared.hide()
                }
                finish(placeholders)
                body(delivery.urls)
            case .failure(let error):
                finish(placeholders)
                ToastController.shared.show(Self.failureToast(for: error, noun: noun, count: placeholders.count, source: source), near: location, for: .seconds(4))
            }
            discardIfUnused()
        }
    }

    private func finish(_ placeholders: [URL]) {
        guard let drag = Self.drag(ofPlaceholders: placeholders) else { return }
        receipts[drag] = nil
        claims.remove(drag)
    }

    /// "photo" when every placeholder is an image, else "file".
    nonisolated static func noun(for placeholders: [URL]) -> (singular: String, plural: String) {
        placeholders.allSatisfy { FileKind(url: $0) == .image } ? ("photo", "photos") : ("file", "files")
    }

    /// Says what happened in words, not an error code: "Photos didn't hand
    /// over the photo".
    nonisolated static func failureToast(for error: any Error, noun: (singular: String, plural: String), count: Int, source: String?) -> Toast {
        let thing = count == 1 ? "the \(noun.singular)" : "the \(noun.plural)"
        if error is CancellationError {
            return Toast(systemImage: "xmark", title: "Cancelled")
        }
        if error as? PromisedFileError == .notDropped {
            return Toast(systemImage: "exclamationmark.triangle", title: "Nothing was dropped", subtitle: "Let go over the wheel to use \(thing)")
        }
        return Toast(systemImage: "exclamationmark.triangle", title: "\(source ?? "The app") didn’t hand over \(thing)", subtitle: "Try dragging again")
    }

    // MARK: Holding, keeping and cleaning up

    /// Notes that something is reading `urls`; received ones stay until it
    /// calls `release` with the same files.
    func hold(_ urls: [URL]) {
        for url in urls where SaveLocation.isInside(url, Self.receivingFolder) {
            holds[url.standardizedFileURL.path, default: 0] += 1
        }
    }

    func release(_ urls: [URL]) {
        for url in urls where SaveLocation.isInside(url, Self.receivingFolder) {
            let path = url.standardizedFileURL.path
            guard let count = holds[path] else { continue }
            holds[path] = count > 1 ? count - 1 : nil
        }
        discardIfUnused()
    }

    /// Moves received files to `keptFolder`, so they outlast the cleanup.
    func keep(_ urls: [URL]) -> [URL] {
        Self.move(urls, receivedIn: Self.receivingFolder, into: Self.keptFolder)
    }

    /// Deletes received folders that no drop is still arriving in and nothing
    /// holds files from.
    func discardIfUnused() {
        guard isStarted else { return }
        Self.removeReceived(in: Self.receivingFolder, sparing: Set(receipts.values.map(\.folder)), held: Array(holds.keys))
    }

    /// Moves each file under `root` to the same-named folder under `kept`.
    /// One that can't be moved stays where it is.
    nonisolated static func move(_ urls: [URL], receivedIn root: URL, into kept: URL, fileManager: FileManager = .default) -> [URL] {
        urls.map { url in
            guard SaveLocation.isInside(url, root), url.standardizedFileURL != root.standardizedFileURL else { return url }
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

    /// Deletes everything in `root` but the folders in `spared` and those
    /// holding a path in `held`.
    nonisolated static func removeReceived(in root: URL, sparing spared: Set<URL>, held: [String], fileManager: FileManager = .default) {
        let sparedPaths = Set(spared.map(\.standardizedFileURL.path))
        let contents = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for url in contents where !sparedPaths.contains(url.standardizedFileURL.path) {
            guard !held.contains(where: { SaveLocation.isInside(URL(fileURLWithPath: $0), url) }) else { continue }
            try? fileManager.removeItem(at: url)
        }
    }

    /// Deletes the folders in `kept` made before `cutoff` that hold none of
    /// the files in `spared`.
    nonisolated static func sweepKept(in kept: URL, sparing spared: [URL], before cutoff: Date, fileManager: FileManager = .default) {
        let contents = (try? fileManager.contentsOfDirectory(at: kept, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in contents {
            guard !spared.contains(where: { SaveLocation.isInside($0, folder) }) else { continue }
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantFuture
            if created < cutoff { try? fileManager.removeItem(at: folder) }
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
        case .notDelivered: "The app didn’t hand over the files."
        }
    }
}

/// Gathers the files a drop's promises deliver, one `reader` call each, on
/// the promise queue. How many files the promises name is only a guide
/// (older-style ones list each type once, however many files they write), so
/// it finishes once that many have come and then nothing more for a moment;
/// or, if fewer come, once nothing more has come for a long while. Ends with
/// every file that arrived and how many didn't, or the first error if none
/// did. Internal, not private, for tests.
final class PromiseCollector: @unchecked Sendable {
    struct Delivery: Equatable, Sendable {
        var urls: [URL]
        /// Files promised that failed or never came.
        var missing: Int
    }

    private let quietPeriod: Duration
    private let stallTimeout: Duration
    private let lock = NSLock()
    private var expected: Int?
    private var arrived = 0
    private var urls: [URL] = []
    private var failures = 0
    private var firstError: (any Error)?
    /// Changes on every arrival, so a check scheduled before it is moot.
    private var generation = 0
    private var outcome: Result<Delivery, any Error>?
    private var continuation: CheckedContinuation<Delivery, any Error>?

    /// - Parameters:
    ///   - quietPeriod: How long to wait after the expected count for more.
    ///   - stallTimeout: How long to wait for the rest once one file has
    ///     come but fewer than expected. (An iCloud original can take a while
    ///     to download; the toast's × is there for anyone who won't wait.)
    init(quietPeriod: Duration = .milliseconds(300), stallTimeout: Duration = .seconds(60)) {
        self.quietPeriod = quietPeriod
        self.stallTimeout = stallTimeout
    }

    /// What AppKit calls with each file. Not bound to any actor, since it's
    /// called on the promise queue.
    var reader: @Sendable (URL, (any Error)?) -> Void {
        { [self] url, error in received(url, error: error) }
    }

    /// How many files the promises name, known once receiving has started.
    func expect(_ count: Int) {
        lock.withLock {
            guard outcome == nil else { return }
            if count <= 0, arrived == 0 {
                finish(.failure(PromisedFileError.nothingPromised))
                return
            }
            expected = count
            scheduleCheck()
        }
    }

    func received(_ url: URL, error: (any Error)?) {
        lock.withLock {
            guard outcome == nil else { return }
            arrived += 1
            if let error {
                failures += 1
                if firstError == nil { firstError = error }
            } else {
                urls.append(url)
            }
            scheduleCheck()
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

    func result() async throws -> Delivery {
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
    private func scheduleCheck() {
        generation += 1
        guard let expected else { return }
        let wait: Duration
        if arrived >= expected {
            wait = quietPeriod
        } else if arrived > 0 {
            wait = stallTimeout
        } else {
            return
        }
        let scheduled = generation
        let (seconds, attoseconds) = wait.components
        let nanoseconds = Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000)
        DispatchQueue.global().asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) { [self] in
            lock.withLock {
                guard generation == scheduled, outcome == nil else { return }
                let missing = failures + max(expected - arrived, 0)
                finish(urls.isEmpty ? .failure(firstError ?? PromisedFileError.notDelivered) : .success(Delivery(urls: urls, missing: missing)))
            }
        }
    }

    /// Call with the lock held.
    private func finish(_ result: Result<Delivery, any Error>) {
        outcome = result
        continuation?.resume(with: result)
        continuation = nil
    }
}
