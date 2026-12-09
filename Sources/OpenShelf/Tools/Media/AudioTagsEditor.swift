import AppKit
import SwiftUI

/// The audio "Tags" tool: title, artist, album, album artist, track, disc,
/// year, genre, comment and cover art, for one file or several (a field the
/// files disagree on shows "Mixed" and is left alone unless typed over).
/// Remove All takes every tag and the cover out. Saved as a copy beside each
/// file unless "Change the original files" is on; the sound is copied as it is.
///
/// From djnesmith/OpenShelf 01bfaa5 (David NeSmith).
struct AudioTagsEditor: View {
    static let windowSize = CGSize(width: 470, height: 520)

    let urls: [URL]
    let actions: EditorActions

    @State private var originals: [AudioTags.Fields] = []
    @State private var mixed: Set<AudioTags.Key> = []
    @State private var edited: [AudioTags.Key: String] = [:]
    @State private var cover: AudioTags.Cover = .keep
    /// The cover of a single file, as it is now.
    @State private var currentCover: NSImage?
    @State private var inPlace = false
    @State private var isLoading = true
    @State private var isWorking = false

    private var shared: AudioTags.Fields { AudioTags.shared(originals).fields }

    /// Whether every file's format holds cover art.
    private var holdsCover: Bool { urls.allSatisfy(AudioTags.holdsCover) }

    private enum Plan {
        case unchanged
        case write(AudioTags.Fields)
        case removeAll
    }

    /// What each file gets: its own tags with only the fields typed into
    /// changed. Every field emptied and the cover removed takes everything out.
    private var plans: [Plan] {
        originals.map { original in
            let typed = edited
            let changes = AudioTags.changes(from: original, to: original.merging(typed) { _, new in new })
            if cover == .remove, AudioTags.applying(changes, to: original).isEmpty { return .removeAll }
            if changes.isEmpty && cover == .keep { return .unchanged }
            return .write(changes)
        }
    }

    private var canSave: Bool {
        !isLoading && !isWorking && plans.contains { if case .unchanged = $0 { false } else { true } }
    }

    var body: some View {
        EditorChrome(
            title: "Tags",
            primaryTitle: isWorking ? "Saving…" : "Save",
            isPrimaryEnabled: canSave,
            actions: actions,
            onReset: {
                edited = [:]
                cover = .keep
            },
            onPrimary: save
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if isLoading {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    form
                }
                Spacer(minLength: 0)
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var form: some View {
        field(.title)
        field(.artist)
        field(.album)
        field(.albumArtist)
        EditorRow(label: AudioTags.Key.track.label) {
            textField(.track)
            Text(AudioTags.Key.disc.label).font(.system(size: 12)).foregroundStyle(.secondary)
            textField(.disc)
        }
        EditorRow(label: AudioTags.Key.year.label) {
            textField(.year).frame(width: 64)
            Text(AudioTags.Key.genre.label).font(.system(size: 12)).foregroundStyle(.secondary)
            textField(.genre)
        }
        field(.comment)
        if holdsCover {
            EditorRow(label: "Cover") {
                coverPicture
                Text(coverDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Choose…", action: chooseCover)
                Button("Remove") { cover = .remove }
                    .disabled(cover == .remove)
            }
        }
        HStack {
            Spacer()
            Button("Remove All") {
                for key in AudioTags.Key.allCases { edited[key] = "" }
                cover = .remove
            }
            .help("Clear every tag and the cover; saving then writes a clean copy")
        }
        Divider().padding(.vertical, 2)
        Toggle("Change the original files", isOn: $inPlace)
            .font(.system(size: 12))
            .help("Off: each file is saved as a copy beside it, “… Tagged”. On: each file is replaced once its changed copy is complete.")
    }

    private func field(_ key: AudioTags.Key) -> some View {
        EditorRow(label: key.label) { textField(key) }
    }

    private func textField(_ key: AudioTags.Key) -> some View {
        TextField(mixed.contains(key) && edited[key] == nil ? "Mixed" : "", text: binding(for: key))
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel(key.label)
    }

    private var coverPicture: some View {
        Group {
            if case .replace(let url) = cover, let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else if cover == .keep, let currentCover {
                Image(nsImage: currentCover).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: cover == .remove ? "photo.badge.minus" : "photo")
                    .font(.system(size: 16, weight: .light))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.07))
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .accessibilityLabel("Cover")
    }

    private var coverDescription: String {
        switch cover {
        case .keep: urls.count == 1 && currentCover == nil ? "None" : "Kept"
        case .remove: "Removed when saved"
        case .replace(let url): url.lastPathComponent
        }
    }

    private func binding(for key: AudioTags.Key) -> Binding<String> {
        Binding(get: { edited[key] ?? shared[key] ?? "" }, set: { edited[key] = $0 })
    }

    private func load() async {
        var read: [AudioTags.Fields] = []
        for url in urls { read.append((try? await AudioTags.read(url)) ?? [:]) }
        originals = read
        mixed = AudioTags.shared(read).mixed
        isLoading = false
        if urls.count == 1, holdsCover, let file = await AudioTags.extractCover(urls[0]) {
            currentCover = NSImage(contentsOf: file)
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func chooseCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        cover = .replace(url)
    }

    private func save() {
        isWorking = true
        let jobs = Array(zip(urls, plans))
        let cover = cover
        let inPlace = inPlace
        Task {
            var outcome = SaveOutcome(saved: [], savedLabel: "tagged", unchangedLabel: "unchanged")
            do {
                for (url, plan) in jobs {
                    switch plan {
                    case .unchanged:
                        outcome.unchanged += 1
                    case .write(let changes):
                        outcome.saved.append(try await AudioTags.write(url, changes: changes, cover: cover, inPlace: inPlace))
                    case .removeAll:
                        outcome.saved.append(try await AudioTags.removeAll(url, inPlace: inPlace))
                    }
                }
                isWorking = false
                actions.finished(outcome)
            } catch {
                isWorking = false
                actions.failed(error)
            }
        }
    }
}
