import AppKit
import SwiftUI

/// Settings → General → Storage: what OpenShelf keeps on this Mac, how much
/// room it takes, and removing it, a piece at a time or all at once.
struct StorageSection: View {
    let storage: StorageModel
    @State private var isConfirmingRemoveAll = false

    var body: some View {
        Section {
            ForEach(storage.items) { item in
                StorageRow(item: item, storage: storage)
            }
            LabeledContent {
                HStack(spacing: 10) {
                    SizeText(bytes: storage.total)
                    Button("Remove All…") { isConfirmingRemoveAll = true }
                }
            } label: {
                Text("All OpenShelf data")
                if let failure = storage.failure {
                    Text(failure)
                        .foregroundStyle(.red)
                }
            }
            .confirmationDialog("Remove all of OpenShelf’s data?", isPresented: $isConfirmingRemoveAll) {
                Button("Move to Trash and Quit", role: .destructive) { storage.removeAll() }
            } message: {
                Text("The tools OpenShelf installed, speech models, practice files, files from Shortcuts, saved shelves, watched folders and caches go to the Trash, and its settings are reset. Then OpenShelf quits. Files you converted or edited stay where they are.")
            }
        } header: {
            Text("Storage")
        } footer: {
            Text("What OpenShelf keeps in ~/Library/Application Support/OpenShelf and its caches. Removing moves it to the Trash. To uninstall, choose Remove All, then drag OpenShelf from Applications to the Trash. With Homebrew, `brew uninstall --cask --zap openshelf` does both.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { storage.refresh() }
    }
}

/// One thing OpenShelf keeps, its size, and Remove or Clear.
private struct StorageRow: View {
    let item: StorageItem
    let storage: StorageModel
    @State private var isConfirming = false

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                SizeText(bytes: storage.sizes[item])
                if let reveal {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([reveal])
                    } label: {
                        Image(systemName: "magnifyingglass.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
                    .accessibilityLabel("Show \(item.title) in Finder")
                }
                if let action = item.action {
                    Button(action) { isConfirming = true }
                }
            }
        } label: {
            Text(item.title)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(item.caption)
        }
        .confirmationDialog(item.confirmationTitle, isPresented: $isConfirming) {
            Button(item == .caches ? "Clear" : "Move to Trash", role: .destructive) { storage.remove(item) }
        } message: {
            Text(item.confirmationMessage)
        }
    }

    /// What Show in Finder selects.
    private var reveal: URL? {
        let locations = storage.locations
        return switch item {
        case .settings: StorageLocations.exists(locations.preferences) ? locations.preferences : nil
        default: locations.urls(of: item, installed: storage.installer.installed).first
        }
    }
}

/// A size, or a dash while it's being measured.
private struct SizeText: View {
    let bytes: Int64?

    var body: some View {
        Text(bytes.map(StorageSize.formatted) ?? "—")
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }
}
