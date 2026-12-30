import AppKit

/// Runs file jobs one batch at a time, reporting progress in a toast next to
/// the pointer. Used by the Convert wheel and by one-click tools.
@MainActor
final class ConversionRunner {
    static let shared = ConversionRunner()

    /// Produces the files written for one job's inputs, reporting 0...1 progress.
    typealias Operation = @Sendable ([URL], @escaping @Sendable (Double) -> Void) async throws -> [URL]

    private var current: Task<Void, Never>?

    /// Called with the files a batch wrote, and the shelf the operation was
    /// started from, if any. Wired once at launch to add them back to that
    /// shelf when Settings → Shelves allows it.
    var onSaved: (([URL], Shelf.ID?) -> Void)?

    /// Called with each job's files as soon as they're written, before the
    /// rest of the batch finishes. Wired once at launch so watched folders
    /// can tell OpenShelf's own output from files that arrived.
    var onJobSaved: (@MainActor @Sendable ([URL]) -> Void)?

    /// Where conversions are copied when asked to be; tests use their own.
    var pasteboard = NSPasteboard.general

    /// Whether jobs started now come from someone at the Mac, who can use the
    /// Reveal and Undo buttons; see `unattended`.
    private var offersActions = true

    /// Runs jobs `body` starts with plain confirmations: what a watched folder
    /// did by itself shouldn't put buttons under someone's pointer.
    func unattended(_ body: () -> Void) {
        offersActions = false
        defer { offersActions = true }
        body()
    }

    /// - Parameters:
    ///   - settings: How to encode; nil for Settings → Output's, read now so
    ///     a change mid-batch doesn't mix two kinds of output.
    ///   - clip: The part of a video to make a GIF of (see `MediaConversion`).
    ///   - copies: Whether to put the results on the clipboard too; nil goes
    ///     by Settings → Output. Unattended conversions never do.
    ///   - folder: Where to save instead of next to the originals, being
    ///     looked up since the drop; see `DropPlace`.
    ///   - skipped: Selected files left out of `urls`, for the confirmation.
    ///   - sourceShelfID: The shelf `urls` were dragged or selected from, if any.
    func convert(_ urls: [URL], to format: OutputFormat, settings: OutputSettings? = nil, clip: ClosedRange<Double>? = nil, copies: Bool? = nil, into folder: Task<DropPlace.Folder, Never>? = nil, skipped: Int = 0, near location: NSPoint = NSEvent.mouseLocation, sourceShelfID: Shelf.ID? = nil) {
        let tools = ExternalTools.current
        if offersActions { RepeatConversion.shared.last = .init(format: format, settings: settings, copies: copies) }
        let copies = offersActions && (copies ?? Preferences.shared.copiesConversions)
        let settings = settings ?? Preferences.shared.output
        let isArchive = ConversionCatalog.archiveFormats.contains(format)
        let title = if isArchive {
            "Compressing to \(format.title)"
        } else if format == .extract {
            "Extracting"
        } else {
            "Converting to \(format.title)"
        }
        // Several files go into one archive; everything else converts per file.
        let jobs: [[URL]] = isArchive ? [urls] : urls.map { [$0] }
        run(title: title, jobs: jobs, savedSubtitle: format == .extract ? nil : "as \(format.title)", outcome: SaveOutcome(saved: [], unchanged: skipped, unchangedLabel: "skipped"), copies: copies, into: folder, near: location, sourceShelfID: sourceShelfID) { sources, progress in
            if isArchive { return [try await ArchiveConversion.pack(sources, as: format)] }
            return try await Converter.convert(sources[0], to: format, tools: tools, settings: settings, clip: clip, progress: progress)
        }
    }

    /// Queues `jobs` behind any batch already running.
    /// - Parameter outcome: The words for the confirmation. A job that
    ///   returns no files left its own alone, and is counted as unchanged.
    func run(
        title: String,
        jobs: [[URL]],
        savedSubtitle: String? = nil,
        keepsFormat: Bool = false,
        outcome: SaveOutcome = SaveOutcome(saved: []),
        copies: Bool = false,
        into folder: Task<DropPlace.Folder, Never>? = nil,
        near location: NSPoint = NSEvent.mouseLocation,
        sourceShelfID: Shelf.ID? = nil,
        operation: @escaping Operation
    ) {
        guard !jobs.isEmpty else { return }
        let previous = current
        let offersActions = offersActions
        // Files received from another app stay until the batch is done with them.
        let sources = jobs.flatMap { $0 }
        PromisedFiles.shared.hold(sources)
        current = Task { [weak self] in
            // Batches queue behind each other so their toasts don't collide.
            await previous?.value
            await self?.execute(title: title, jobs: jobs, savedSubtitle: savedSubtitle, keepsFormat: keepsFormat, outcome: outcome, copies: copies, into: folder, near: location, sourceShelfID: sourceShelfID, offersActions: offersActions, operation: operation)
            PromisedFiles.shared.release(sources)
        }
    }

    /// The folder to save a batch in, or why the one it was dragged over isn't
    /// used; neither when results go next to the originals as usual.
    static func choice(_ folder: DropPlace.Folder?, for sources: [URL]) -> (SaveLocation.Choice?, note: String?) {
        switch folder {
        case nil, .some(.none): return (nil, nil)
        case .notPermitted: return (nil, "OpenShelf isn’t allowed to control Finder")
        case .found(let url):
            // Already where they are.
            if sources.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL.path == url.standardizedFileURL.path }) { return (nil, nil) }
            guard let choice = SaveLocation.Choice(url, for: sources) else {
                return (nil, "Can’t save in “\(FileManager.default.displayName(atPath: url.path))”")
            }
            return (choice, nil)
        }
    }

    /// Returns when every batch started so far is done, for tests.
    func finish() async {
        await current?.value
    }

    private func execute(
        title: String,
        jobs: [[URL]],
        savedSubtitle: String?,
        keepsFormat: Bool,
        outcome: SaveOutcome,
        copies: Bool,
        into folder: Task<DropPlace.Folder, Never>?,
        near location: NSPoint,
        sourceShelfID: Shelf.ID?,
        offersActions: Bool,
        operation: @escaping Operation
    ) async {
        let toasts = ToastController.shared
        let total = jobs.count
        let onJobSaved = onJobSaved
        let job = Task {
            var saved: [URL] = []
            var unchanged = 0
            var failures: [String] = []
            var notAllowed: AutomationNotAllowed?
            let (choice, choiceNote) = Self.choice(await folder?.value, for: jobs.flatMap { $0 })
            for (index, sources) in jobs.enumerated() {
                if Task.isCancelled { break }
                let step = StepProgress(index: index, total: total) { toasts.updateProgress($0, subtitle: $1) }
                do {
                    let outputs = try await SaveLocation.$choice.withValue(choice) {
                        try await operation(sources) { fraction in
                            Task { @MainActor in step.report(fraction) }
                        }
                    }
                    saved += outputs
                    if outputs.isEmpty { unchanged += 1 }
                    onJobSaved?(outputs)
                } catch is CancellationError {
                    step.cancel()
                    break
                } catch let refusal as AutomationNotAllowed {
                    // The rest would be refused the same way.
                    step.cancel()
                    notAllowed = refusal
                    break
                } catch {
                    failures.append("\(sources[0].lastPathComponent): \(error.localizedDescription)")
                }
                step.finish(subtitle: "\(index + 1) of \(total) saved")
            }
            return (saved, unchanged, failures, notAllowed, choice, choiceNote)
        }

        toasts.showProgress(Toast(systemImage: "arrow.triangle.2.circlepath", title: title, subtitle: "0 of \(total) saved", progress: .determinate(0)), near: location) {
            job.cancel()
        }
        let (saved, unchanged, failures, notAllowed, choice, choiceNote) = await job.value
        if !saved.isEmpty { onSaved?(saved, sourceShelfID) }
        // Only a batch that went through replaces what's on the clipboard.
        var copied: (to: NSPasteboard, changeCount: Int)?
        if copies, !saved.isEmpty, failures.isEmpty, notAllowed == nil, !job.isCancelled {
            copied = (pasteboard, FileActions.copyFiles(saved, to: pasteboard))
        }
        // For whatever was written, also when the rest failed or was cancelled.
        let actions = offersActions ? SavedFilesActions.buttons(for: saved, madeFrom: jobs.flatMap { $0 }, copied: copied) : []

        if job.isCancelled {
            toasts.show(Toast(systemImage: "xmark", title: "Cancelled", subtitle: saved.isEmpty ? nil : "\(saved.count) saved"), actions: actions)
        } else if let notAllowed {
            // Like Finder's: the full sentence doesn't fit a toast, so name the
            // setting and open it.
            toasts.show(
                Toast(systemImage: "lock", title: "Allow OpenShelf to control \(notAllowed.appName)", subtitle: "Privacy & Security → Automation"),
                for: .seconds(5)
            )
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        } else if let failure = failures.first {
            let title = failures.count == 1 ? "Something went wrong" : "\(failures.count) files failed"
            toasts.show(Toast(systemImage: "exclamationmark.triangle", title: title, subtitle: failure), for: .seconds(4), actions: actions)
        } else {
            // Worded like the editors' confirmations. Edits say why when they couldn't keep the format;
            // "to Desktop" when there was nowhere to save next to the originals.
            let note = keepsFormat ? zip(jobs.map { $0[0] }, saved).lazy.compactMap { KeepFormat.note(source: $0, output: $1) }.first : nil
            let folderName = choice.map { FileManager.default.displayName(atPath: $0.folder.path) } ?? SaveLocation.redirectedFolderName(sources: jobs.flatMap { $0 }, saved: saved)
            var outcome = outcome
            outcome.saved = saved
            outcome.unchanged += unchanged
            outcome.detail = savedSubtitle
            outcome.folderName = folderName
            outcome.formatNote = choiceNote ?? note
            outcome.isCopied = copied != nil
            toasts.show(outcome.toast, actions: actions)
        }
    }
}

/// Tracks one file's share of the batch toast. Conversions that can't
/// measure their own progress (LibreOffice, Pandoc, AppKit printing…) simply
/// never call `report`; after a short wait with nothing to show, this swaps
/// the toast to a busy bar instead of leaving it looking stuck.
///
/// Internal, not private, for tests.
@MainActor
final class StepProgress {
    /// How long a file gets to report real progress before this gives up and
    /// shows a busy bar instead.
    static let indeterminateDelay: Duration = .milliseconds(350)

    private let index: Int
    private let total: Int
    /// Sets the toast's progress, and its subtitle when given.
    private let update: @MainActor (ToastProgress, String?) -> Void
    /// The late switch to the busy bar; readable so tests can wait for it.
    private(set) var pending: Task<Void, Never>?

    init(index: Int, total: Int, update: @escaping @MainActor (ToastProgress, String?) -> Void) {
        self.index = index
        self.total = total
        self.update = update
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.indeterminateDelay)
            guard let self, !Task.isCancelled else { return }
            self.update(.indeterminate, nil)
        }
    }

    /// `fraction` is this file's own 0...1 progress.
    func report(_ fraction: Double) {
        pending?.cancel()
        update(.determinate((Double(index) + min(max(fraction, 0), 1)) / Double(total)), nil)
    }

    func finish(subtitle: String) {
        pending?.cancel()
        update(.determinate(Double(index + 1) / Double(total)), subtitle)
    }

    func cancel() {
        pending?.cancel()
    }
}
