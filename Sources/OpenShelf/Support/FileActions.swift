import AppKit

/// File operations shared by the Actions wheel and shelf menus.
@MainActor
enum FileActions {
    static func open(_ urls: [URL]) {
        for url in urls {
            NSWorkspace.shared.open(url)
        }
    }

    static func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Puts the files themselves on the clipboard, so pasting in Finder copies them.
    static func copyFiles(_ urls: [URL]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    static func copyPaths(_ urls: [URL]) {
        copyText(urls.map(\.path).joined(separator: "\n"))
    }

    static func copyText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func airDrop(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            NSSound.beep()
            return
        }
        service.perform(withItems: urls)
    }

    static func openInTerminal(_ urls: [URL]) {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        let folders = Set(urls.map { url in
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return isDirectory ? url : url.deletingLastPathComponent()
        })
        NSWorkspace.shared.open(Array(folders), withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Asks for a destination folder, then moves the files into it, asking what to
    /// do about each name already taken there (see `move(_:into:onConflict:trash:)`).
    /// Returns where files went and how many moved, or nil when cancelled.
    @discardableResult
    static func moveWithPrompt(_ urls: [URL]) -> (destination: URL, movedCount: Int, moves: [URL: URL])? {
        let panel = NSOpenPanel()
        panel.title = urls.count == 1 ? "Move “\(urls[0].lastPathComponent)” to…" : "Move \(urls.count) Files to…"
        panel.prompt = "Move"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = startingFolder(for: urls)
        NSApp.activate()
        guard panel.runModal() == .OK, let destination = panel.url else { return nil }

        let result = move(urls, into: destination, onConflict: askAboutConflict)
        rememberFolder(destination, afterMoving: result.moves.count)
        let failures = result.failures
        if !failures.isEmpty {
            let alert = NSAlert()
            alert.messageText = failures.count == 1 ? "A file couldn’t be moved" : "\(failures.count) files couldn’t be moved"
            alert.informativeText = failures.joined(separator: "\n")
            alert.runModal()
        }
        return (destination, result.moves.count, result.moves)
    }

    /// Where Move last put files, as a bookmark, so the folder is found again
    /// after it is renamed or moved. Adapted from David NeSmith's 62488c2.
    static let lastFolderKey = "moveLastFolderBookmark"

    /// Remembers `folder` for the next Move, only when a file actually went there.
    static func rememberFolder(_ folder: URL, afterMoving moved: Int, defaults: UserDefaults = .standard) {
        guard moved > 0, let bookmark = try? folder.bookmarkData() else { return }
        defaults.set(bookmark, forKey: lastFolderKey)
    }

    /// The folder Move last put files in, while it is still a folder outside the
    /// Trash on a mounted disk. Resolving never mounts a disk or shows UI.
    static func lastFolder(defaults: UserDefaults = .standard) -> URL? {
        guard let bookmark = defaults.data(forKey: lastFolderKey) else { return nil }
        var isStale = false
        guard let folder = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
              !folder.standardizedFileURL.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" })
        else { return nil }
        if isStale { rememberFolder(folder, afterMoving: 1, defaults: defaults) }
        return folder
    }

    /// Where Move's folder picker opens: the last folder Move used, or else the
    /// first file's folder.
    static func startingFolder(for urls: [URL], defaults: UserDefaults = .standard) -> URL? {
        lastFolder(defaults: defaults) ?? urls.first?.deletingLastPathComponent()
    }

    /// What to do when a name is already taken in the destination folder.
    /// Adapted from David NeSmith's 634e18d (see docs/FORK_REVIEW.md).
    enum ConflictChoice: Equatable, Sendable {
        /// Give the one being moved a Finder-style number: "Report 2.pdf".
        case keepBoth
        /// Put the existing item in the Trash, then this one in its place.
        case replace
        /// Leave this one where it is and the existing one alone.
        case skip
    }

    struct ConflictDecision: Equatable, Sendable {
        var choice: ConflictChoice
        /// Use the same choice for the rest of this move.
        var applyToAll = false
    }

    /// Asked about one name clash: the item's name, the destination folder, and
    /// whether to offer "Apply to all" (more clashes follow).
    typealias ConflictPrompt = (_ name: String, _ destination: URL, _ offersApplyToAll: Bool) -> ConflictDecision

    /// Moves each item into `destination` and reports where each one went, so
    /// shelves can follow them; skipped and failed items keep their references.
    /// When a name is taken, `onConflict` decides. Replace sends the existing item
    /// (a folder whole, never merged) to the Trash through `trash`, so it can be
    /// put back: nothing is deleted outright. An item already in `destination`
    /// is left as it is, without asking.
    static func move(
        _ urls: [URL],
        into destination: URL,
        onConflict prompt: ConflictPrompt,
        trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) -> (moves: [URL: URL], skipped: Int, failures: [String]) {
        let fileManager = FileManager.default
        func resolvedPath(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        let destinationPath = resolvedPath(destination)
        func isAlreadyThere(_ url: URL) -> Bool { resolvedPath(url.deletingLastPathComponent()) == destinationPath }
        func clashes(_ url: URL) -> Bool {
            !isAlreadyThere(url) && fileManager.fileExists(atPath: destination.appendingPathComponent(url.lastPathComponent).path)
        }
        func numbered(_ url: URL) -> URL {
            let pathExtension = url.pathExtension.isEmpty ? nil : url.pathExtension
            return OutputNaming.uniqueURL(
                in: destination,
                baseName: url.deletingPathExtension().lastPathComponent,
                pathExtension: pathExtension,
                keepsLeadingDots: true
            )
        }

        var clashesLeft = urls.filter(clashes).count
        var moves: [URL: URL] = [:]
        var skipped = 0
        var failures: [String] = []
        var remembered: ConflictChoice?
        for url in urls {
            // Moving an item onto itself changes nothing.
            if isAlreadyThere(url) { continue }
            var target = destination.appendingPathComponent(url.lastPathComponent)
            do {
                if fileManager.fileExists(atPath: target.path) {
                    clashesLeft -= 1
                    let choice: ConflictChoice
                    if let remembered {
                        choice = remembered
                    } else {
                        let decision = prompt(url.lastPathComponent, destination, clashesLeft > 0)
                        choice = decision.choice
                        if decision.applyToAll { remembered = choice }
                    }
                    switch choice {
                    case .skip:
                        skipped += 1
                        continue
                    case .keepBoth:
                        target = numbered(url)
                    case .replace:
                        // Trashing a folder that holds the item would take the item with it.
                        guard !resolvedPath(url).hasPrefix(resolvedPath(target) + "/") else {
                            failures.append("\(url.lastPathComponent): it’s inside the item it would replace")
                            continue
                        }
                        try trash(target)
                    }
                }
                try fileManager.moveItem(at: url, to: target)
                moves[url.standardizedFileURL] = target.standardizedFileURL
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (moves, skipped, failures)
    }

    /// Finder's question: Keep Both (the default, Return), Replace, or Skip (Esc),
    /// with "Apply to all" when more clashes follow.
    private static func askAboutConflict(_ name: String, in destination: URL, offersApplyToAll: Bool) -> ConflictDecision {
        let alert = NSAlert()
        alert.messageText = "An item named “\(name)” already exists in “\(destination.lastPathComponent)”."
        alert.informativeText = "Replace moves the existing item to the Trash. Keep Both gives the one you’re moving a number. Skip leaves both where they are."
        alert.addButton(withTitle: "Keep Both")
        alert.addButton(withTitle: "Replace").hasDestructiveAction = true
        alert.addButton(withTitle: "Skip").keyEquivalent = "\u{1b}"
        if offersApplyToAll {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Apply to all"
        }
        NSApp.activate()
        let choice: ConflictChoice = switch alert.runModal() {
        case .alertFirstButtonReturn: .keepBoth
        case .alertSecondButtonReturn: .replace
        default: .skip
        }
        return ConflictDecision(choice: choice, applyToAll: offersApplyToAll && alert.suppressionButton?.state == .on)
    }

    /// Total size of the regular files among `urls`, or nil if it includes a folder.
    static func totalFileSize(of urls: [URL]) -> Int64? {
        var total: Int64 = 0
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true { return nil }
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }
}
