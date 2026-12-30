import AppKit

/// Runs a Tools-wheel entry: opens its editor, or runs it straight away for
/// one-click tools (Combine, Mute, Clean Metadata, Metadata on media, Read QR).
@MainActor
enum ToolLauncher {
    /// - Parameter sourceShelfID: The shelf `urls` were dragged or selected
    ///   from, if any; carried through so the tool's output can be added
    ///   back to it.
    static func open(_ tool: FileTool, with urls: [URL], near location: NSPoint = NSEvent.mouseLocation, sourceShelfID: Shelf.ID? = nil) {
        guard !urls.isEmpty else { return }
        let runner = ConversionRunner.shared

        switch tool {
        case .compress, .metadata, .edit, .annotate, .addBackground, .crop, .resize, .removeBackground, .redact:
            openImageEditor(tool, with: urls, near: location, sourceShelfID: sourceShelfID)

        case .readQR:
            // Files received from another app stay until they've been read.
            PromisedFiles.shared.hold(urls)
            Task {
                defer { PromisedFiles.shared.release(urls) }
                do {
                    let codes = try await QRReader.read(urls)
                    guard !codes.isEmpty else {
                        ToastController.shared.show(Toast(systemImage: "qrcode", title: "No QR code found"), near: location)
                        return
                    }
                    FileActions.copyText(codes.joined(separator: "\n"))
                    let title = codes.count == 1 ? "Copied QR code" : "Copied \(codes.count) QR codes"
                    ToastController.shared.show(Toast(systemImage: "qrcode", title: title, subtitle: codes[0]), near: location, for: .seconds(3))
                } catch {
                    ToastController.shared.show(Toast(systemImage: "exclamationmark.triangle", title: "Couldn’t read QR code", subtitle: error.localizedDescription), near: location)
                }
            }

        case .combinePDF:
            runner.run(title: "Combining into PDF", jobs: [urls], near: location, sourceShelfID: sourceShelfID) { sources, progress in
                [try await PDFTools.combine(sources, progress: progress)]
            }

        case .mute:
            runner.run(title: "Removing audio", jobs: urls.map { [$0] }, keepsFormat: true, near: location, sourceShelfID: sourceShelfID) { sources, progress in
                [try await MediaTools.mute(sources[0], progress: progress)]
            }

        case .splitImage:
            splitImages(urls, into: 2, near: location, sourceShelfID: sourceShelfID)

        case .gifLoop:
            EditorWindowController.present(size: GIFLoopEditor.windowSize, near: location, sourceShelfID: sourceShelfID) { GIFLoopEditor(urls: urls, actions: $0) }
        case .mediaMetadata:
            runner.run(title: "Removing metadata", jobs: urls.map { [$0] }, keepsFormat: true, near: location, sourceShelfID: sourceShelfID) { sources, progress in
                [try await MediaTools.stripMetadata(sources[0], progress: progress)]
            }

        case .cleanMetadata:
            let words = SaveOutcome(saved: [], savedLabel: "cleaned", unchangedLabel: "already clean")
            runner.run(title: "Removing metadata", jobs: urls.map { [$0] }, outcome: words, near: location, sourceShelfID: sourceShelfID) { sources, _ in
                try MetadataStripper.cleanCopy(of: sources[0]).map { [$0] } ?? []
            }

        case .mono:
            runner.run(title: "Mixing to mono", jobs: urls.map { [$0] }, keepsFormat: true, near: location, sourceShelfID: sourceShelfID) { sources, progress in
                [try await MediaTools.mono(sources[0], progress: progress)]
            }

        case .ocr:
            EditorWindowController.present(size: OCREditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { OCREditor(urls: urls, actions: $0) }

        case .organizePages:
            EditorWindowController.present(size: PDFPagesEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { PDFPagesEditor(urls: urls, actions: $0) }
        case .splitPDF:
            EditorWindowController.present(size: PDFSplitEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { PDFSplitEditor(urls: urls, actions: $0) }
        case .pdfImages:
            EditorWindowController.present(size: PDFImagesEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { PDFImagesEditor(urls: urls, actions: $0) }
        case .compressPDF:
            EditorWindowController.present(size: PDFCompressEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { PDFCompressEditor(urls: urls, actions: $0) }
        case .pdfMetadata:
            EditorWindowController.present(size: PDFMetadataEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { PDFMetadataEditor(urls: urls, actions: $0) }

        case .trim:
            EditorWindowController.present(size: MediaTrimEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { MediaTrimEditor(urls: urls, actions: $0) }
        case .speed:
            EditorWindowController.present(size: MediaSpeedEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { MediaSpeedEditor(urls: urls, actions: $0) }
        case .volume:
            EditorWindowController.present(size: MediaVolumeEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { MediaVolumeEditor(urls: urls, actions: $0) }
        case .audioTags:
            EditorWindowController.present(size: AudioTagsEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { AudioTagsEditor(urls: urls, actions: $0) }
        case .cropVideo:
            EditorWindowController.present(size: VideoCropEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { VideoCropEditor(urls: urls, actions: $0) }
        case .compressVideo:
            EditorWindowController.present(size: VideoCompressEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { VideoCompressEditor(urls: urls, actions: $0) }
        case .mergeMedia:
            EditorWindowController.present(size: MediaMergeEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { MediaMergeEditor(urls: urls, actions: $0) }
        case .splitMedia:
            EditorWindowController.present(size: MediaSplitEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { MediaSplitEditor(urls: urls, actions: $0) }
        case .rotateVideo:
            EditorWindowController.present(size: VideoRotateEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { VideoRotateEditor(urls: urls, actions: $0) }
        case .fitSize:
            EditorWindowController.present(size: FitSizeEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { FitSizeEditor(urls: urls, actions: $0) }
        case .stillFrame:
            EditorWindowController.present(size: StillFrameEditor.windowSize(for: urls.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { StillFrameEditor(urls: urls, actions: $0) }
        }
    }

    /// Cuts each image into `parts` horizontal strips (Split and its own wheel).
    static func splitImages(_ urls: [URL], into parts: Int, near location: NSPoint = NSEvent.mouseLocation, sourceShelfID: Shelf.ID? = nil) {
        guard !urls.isEmpty else { return }
        ConversionRunner.shared.run(title: "Splitting", jobs: urls.map { [$0] }, keepsFormat: true, near: location, sourceShelfID: sourceShelfID) { sources, _ in
            try ImageSplit.splitHorizontally(sources[0], parts: parts)
        }
    }

    private static func openImageEditor(_ tool: FileTool, with urls: [URL], near location: NSPoint, sourceShelfID: Shelf.ID?) {
        let images: [EditableImage]
        do {
            images = try urls.map(EditableImage.load)
        } catch {
            ToastController.shared.show(Toast(systemImage: "exclamationmark.triangle", title: "Couldn’t open image", subtitle: error.localizedDescription))
            return
        }
        guard !images.isEmpty else { return }

        switch tool {
        case .crop:
            EditorWindowController.present(size: CropEditor.windowSize(for: images.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { CropEditor(images: images, actions: $0) }
        case .addBackground:
            EditorWindowController.present(size: AddBackgroundEditor.windowSize(for: images.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { AddBackgroundEditor(images: images, actions: $0) }
        case .annotate:
            EditorWindowController.present(size: AnnotateEditor.windowSize(for: images.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { AnnotateEditor(images: images, actions: $0) }
        case .redact:
            EditorWindowController.present(size: RedactEditor.windowSize(for: images.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { RedactEditor(images: images, actions: $0) }
        case .edit:
            EditorWindowController.present(size: AdjustEditor.windowSize(for: images.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { AdjustEditor(images: images, actions: $0) }
        case .compress:
            EditorWindowController.present(size: CompressEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { CompressEditor(images: images, actions: $0) }
        case .metadata:
            EditorWindowController.present(size: MetadataEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { MetadataEditor(images: images, actions: $0) }
        case .resize:
            EditorWindowController.present(size: ResizeEditor.windowSize, near: location, sourceShelfID: sourceShelfID, sources: urls) { ResizeEditor(images: images, actions: $0) }
        case .removeBackground:
            EditorWindowController.present(size: RemoveBackgroundEditor.windowSize(for: images.count), near: location, sourceShelfID: sourceShelfID, sources: urls) { RemoveBackgroundEditor(images: images, actions: $0) }
        default:
            break
        }
    }
}
