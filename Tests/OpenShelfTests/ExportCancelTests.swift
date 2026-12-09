@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import OpenShelf

/// A cancel can land before an export session has started, while it starts,
/// or while it runs. AVFoundation raises an Objective-C exception (which
/// kills the app) if a session that was cancelled before it started is then
/// told to export, so none of these may crash.
@Suite(.serialized)
struct ExportCancelTests {
    /// `seconds` of video, written natively so ffmpeg isn't needed: plain
    /// 640×360 frames, or 720p noise, which takes the encoder a while.
    private static func makeClip(in folder: URL, seconds: Int = 2, noisy: Bool = false) async throws -> URL {
        let url = folder.appendingPathComponent("Clip.mov")
        let size = noisy ? (width: 1280, height: 720) : (width: 640, height: 360)
        // Made once; each frame starts at a different place in it.
        var noise: [UInt8] = []
        if noisy {
            var state: UInt64 = 0x9E37_79B9_7F4A_7C15
            noise = (0..<(size.width * size.height * 8)).map { _ in
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                return UInt8(truncatingIfNeeded: state)
            }
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width,
            kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let bytes = CVPixelBufferGetDataSize(pixels)
            if noisy {
                let offset = frame * 7_919 % (noise.count - bytes)
                noise.withUnsafeBytes { CVPixelBufferGetBaseAddress(pixels)!.copyMemory(from: $0.baseAddress! + offset, byteCount: bytes) }
            } else {
                memset(CVPixelBufferGetBaseAddress(pixels)!, Int32(frame * 4 % 256), bytes)
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        return url
    }

    private static func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-export-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func session(for clip: URL) async throws -> AVAssetExportSession {
        try await MediaTools.makeSession(for: AVURLAsset(url: clip), presets: [AVAssetExportPresetHighestQuality], fileType: .mov)
    }

    /// Runs `work` in a task that is cancelled before its first line.
    private static func alreadyCancelled<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async -> Result<T, Error> {
        let task = Task { () async throws -> T in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await work()
        }
        return await task.result
    }

    private static func visibleFiles(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    // MARK: The export plumbing itself

    @Test func cancelledBeforeTheExportStartsNeverStartsIt() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Self.makeClip(in: folder)
        let box = SessionBox(session: try await Self.session(for: clip))
        let destination = folder.appendingPathComponent("Out.mov")

        let result = await Self.alreadyCancelled {
            try await MediaTools.export(box.session, to: destination, fileType: .mov) { _ in }
        }
        #expect(throws: CancellationError.self) { try result.get() }
        // It was never told to export, so it hasn't written anything either.
        #expect(box.session.status != .exporting && box.session.status != .completed)
        #expect(Self.visibleFiles(in: folder) == ["Clip.mov"])
    }

    @Test func aCancelAtAnyMomentEitherFinishesOrCancelsCleanly() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Long enough that the later cancels land mid-export.
        let clip = try await Self.makeClip(in: folder, seconds: 20)

        // From before the task has run at all to well into the export.
        let delays: [Duration] = [.zero, .microseconds(50), .microseconds(500), .milliseconds(2), .milliseconds(10), .milliseconds(40), .milliseconds(150)]
        for (index, delay) in delays.enumerated() {
            let destination = folder.appendingPathComponent("Out \(index).mov")
            let box = SessionBox(session: try await Self.session(for: clip))
            let task = Task {
                try await MediaTools.export(box.session, to: destination, fileType: .mov) { _ in }
            }
            if delay > .zero { try await Task.sleep(for: delay) }
            task.cancel()
            switch await task.result {
            case .success:
                // It finished before the cancel arrived: the file is whole.
                let tracks = try await AVURLAsset(url: destination).loadTracks(withMediaType: .video)
                #expect(tracks.count == 1)
            case .failure(let error):
                #expect(error is CancellationError, "delay \(delay): \(error)")
                #expect(!FileManager.default.fileExists(atPath: destination.path))
            }
        }
    }

    @Test func aCancelMidExportStopsIt() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Self.makeClip(in: folder, seconds: 10, noisy: true)
        let destination = folder.appendingPathComponent("Out.mov")
        let box = SessionBox(session: try await Self.session(for: clip))
        let progress = ProgressLog()
        let task = Task {
            try await MediaTools.export(box.session, to: destination, fileType: .mov) { progress.add($0) }
        }
        try await progress.waitForWork()
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(box.session.status == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func manyRacingCancelsNeverCrash() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Self.makeClip(in: folder)

        // Cancels from another thread at the same moment the export starts.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<24 {
                let box = SessionBox(session: try await Self.session(for: clip))
                let destination = folder.appendingPathComponent("Race \(index).mov")
                group.addTask {
                    let task = Task {
                        try await MediaTools.export(box.session, to: destination, fileType: .mov) { _ in }
                    }
                    DispatchQueue.global().async { task.cancel() }
                    _ = await task.result
                }
            }
            try await group.waitForAll()
        }
    }

    // MARK: Through the tools people use

    @Test func toolsCancelledBeforeTheyExportDontCrash() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Self.makeClip(in: folder)
        let none = ExternalTools(ffmpeg: nil, cwebp: nil)

        // Each loads the file before exporting, so the cancel is already
        // waiting when the export session would start.
        let results: [Result<URL, Error>] = [
            await Self.alreadyCancelled { try await MediaTools.mute(clip, tools: none) { _ in } },
            await Self.alreadyCancelled { try await MediaTools.changeSpeed(clip, rate: 2, keepsPitch: true, tools: none) { _ in } },
            await Self.alreadyCancelled { try await MediaConversion.convert(clip, to: .mp4, tools: none) { _ in } },
            await Self.alreadyCancelled {
                try await MediaTools.exportRange(clip, range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), suffix: "Trimmed", tools: none) { _ in }
            },
        ]
        for result in results {
            #expect(throws: CancellationError.self) { try result.get() }
        }
        #expect(Self.visibleFiles(in: folder) == ["Clip.mov"])
    }

    // MARK: The session runner

    @Test func theRunnerNeverStartsACancelledSession() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Self.makeClip(in: folder)
        let session = try await Self.session(for: clip)
        session.outputURL = folder.appendingPathComponent("Out.mov")
        session.outputFileType = .mov

        let run = ExportSessionRun(session)
        run.cancel()
        run.cancel()
        #expect(await run.run() == false)
        // Running again neither starts it nor raises.
        #expect(await run.run() == false)
        #expect(session.status == .unknown || session.status == .waiting || session.status == .cancelled)
    }

    @Test func theRunnerStartsASessionOnlyOnce() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try await Self.makeClip(in: folder)
        let session = try await Self.session(for: clip)
        session.outputURL = folder.appendingPathComponent("Out.mov")
        session.outputFileType = .mov

        let run = ExportSessionRun(session)
        #expect(await run.run() == true)
        #expect(session.status == .completed)
        // A second run doesn't call exportAsynchronously again (which raises).
        #expect(await run.run() == false)
        // Cancelling once it's over does nothing.
        run.cancel()
        #expect(session.status == .completed)
    }
}

/// Lets a session cross into a task; AVFoundation doesn't mark it Sendable.
private struct SessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
}
