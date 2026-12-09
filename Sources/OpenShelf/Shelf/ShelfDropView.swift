import AppKit
import SwiftUI

/// The shelf window's content view, which takes files dropped anywhere on it.
///
/// The URLs are read straight off the drag pasteboard, so a dropped file is on
/// the shelf the moment the mouse comes up. (SwiftUI's `dropDestination` loads
/// them through item providers instead, which took one to three seconds.)
/// Thumbnails then fill in asynchronously.
///
/// Files that Photos, Mail or Safari only promise are received at the drop
/// and kept (see `PromisedFiles`), then added once they've arrived.
final class ShelfDropView: NSView {
    private let shelf: Shelf

    init(shelf: Shelf) {
        self.shelf = shelf
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL] + PromisedFiles.promiseTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let canDrop = !fileURLs(in: sender).isEmpty
        shelf.isDropTargeted = canDrop
        return canDrop ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        shelf.isDropTargeted ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        shelf.isDropTargeted = false
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        shelf.isDropTargeted = false
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        shelf.isDropTargeted = false
        let urls = fileURLs(in: sender)
        guard !urls.isEmpty else { return false }
        guard PromisedFiles.arePlaceholders(urls) else {
            withAnimation(.snappy) { shelf.add(urls) }
            return true
        }
        PromisedFiles.shared.receive(from: sender.draggingPasteboard)
        let location = NSEvent.mouseLocation
        Task { [shelf] in
            await PromisedFiles.shared.deliver(urls, near: location) { received in
                let kept = PromisedFiles.shared.keep(received)
                withAnimation(.snappy) { shelf.add(kept) }
            }
        }
        return true
    }

    /// The dragged files' URLs, or placeholders for promised files.
    private func fileURLs(in info: any NSDraggingInfo) -> [URL] {
        PromisedFiles.draggedFiles(on: info.draggingPasteboard)
    }
}
