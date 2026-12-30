import AppKit
import Testing
@testable import OpenShelf

/// "Open OpenShelf Wheel" in the Services menu: its Info.plist entry, the files
/// read from a request, and what the launch it causes shows.
@MainActor
struct WheelServiceTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-service-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    /// Runs `body` with a pasteboard of its own, as each request has.
    func withPasteboard<T>(_ body: (NSPasteboard) throws -> T) rethrows -> T {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        return try body(pasteboard)
    }

    func paths(_ urls: [URL]) -> [String] { urls.map(\.path) }

    // MARK: Reading files

    @Test func readsSeveralFilesAndFoldersInOrder() throws {
        let subfolder = folder.appendingPathComponent("Trip", isDirectory: true)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let sent = [try file("b é 1.jpg"), subfolder, try file("a.pdf")]
        let read = withPasteboard { pasteboard in
            pasteboard.writeObjects(sent.map { $0 as NSURL })
            return WheelService.files(on: pasteboard)
        }
        #expect(paths(read) == paths(sent))
    }

    /// The list of paths that older apps, and macOS for their sake, send.
    @Test func readsAnOldStyleListOfPaths() throws {
        let sent = [try file("a.jpg"), try file("b.jpg")]
        let read = withPasteboard { pasteboard in
            let type = NSPasteboard.PasteboardType("NSFilenamesPboardType")
            pasteboard.declareTypes([type], owner: nil)
            pasteboard.setPropertyList(sent.map(\.path), forType: type)
            return WheelService.files(on: pasteboard)
        }
        #expect(paths(read) == paths(sent))
    }

    @Test func followsAFileNamedByItsID() throws {
        let sent = try file("a.jpg")
        let byID = try #require((sent as NSURL).fileReferenceURL() as NSURL?)
        let string = try #require(byID.absoluteString)
        #expect(string.contains(".file/id="))
        let read = withPasteboard { pasteboard in
            pasteboard.clearContents()
            pasteboard.setString(string, forType: .fileURL)
            return WheelService.files(on: pasteboard)
        }
        #expect(read.map(\.lastPathComponent) == ["a.jpg"])
        #expect(read.allSatisfy { !$0.path.contains(".file/id=") })
    }

    @Test func leavesOutLinksTextMissingFilesAndRepeats() throws {
        let sent = try file("a.jpg")
        let read = withPasteboard { pasteboard in
            pasteboard.writeObjects([
                NSURL(string: "https://example.com/a.jpg")!,
                sent.path as NSString,
                folder.appendingPathComponent("gone.jpg") as NSURL,
                sent as NSURL,
                sent as NSURL,
            ])
            return WheelService.files(on: pasteboard)
        }
        #expect(paths(read) == [sent.path])
    }

    // MARK: The request

    @Test func aRequestOpensTheWheelOnceItHasReturned() async throws {
        let sent = try file("a.jpg")
        var opened: [[URL]] = []
        await confirmation { confirm in
            await withCheckedContinuation { done in
                let service = WheelService { urls in
                    opened.append(urls)
                    confirm()
                    done.resume()
                }
                let error = withPasteboard { pasteboard in
                    pasteboard.writeObjects([sent as NSURL])
                    return send(pasteboard, to: service)
                }
                #expect(error == "" && opened.isEmpty)
            }
        }
        #expect(opened.map(paths) == [[sent.path]])
    }

    @Test func aRequestWithoutFilesSaysSo() async {
        let service = WheelService { _ in Issue.record("Opened a wheel for nothing") }
        let error = withPasteboard { pasteboard in
            pasteboard.clearContents()
            pasteboard.setString("hello", forType: .string)
            return send(pasteboard, to: service)
        }
        #expect(!error.isEmpty)
        await Task.yield()
    }

    /// Sends a request as macOS does; returns the error it's given, or "".
    private func send(_ pasteboard: NSPasteboard, to service: WheelService) -> String {
        var error: NSString = ""
        service.openWheel(pasteboard, userData: nil, error: &error)
        return error as String
    }

    // MARK: Info.plist

    @Test func theDeclarationMatchesTheApp() throws {
        let support = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Support/Info.plist")
        let info = try #require(NSDictionary(contentsOf: support) as? [String: Any])
        let services = try #require(info["NSServices"] as? [[String: Any]])
        #expect(services.count == 1)
        let entry = try #require(services.first)
        #expect((entry["NSMenuItem"] as? [String: String])?["default"] == "Open OpenShelf Wheel")
        // The port is the app's name, and the message one the provider answers.
        #expect(entry["NSPortName"] as? String == info["CFBundleName"] as? String)
        let message = try #require(entry["NSMessage"] as? String)
        #expect(WheelService.instancesRespond(to: NSSelectorFromString("\(message):userData:error:")))
        // Files and folders only, never text; shown without being turned on.
        #expect(entry["NSSendFileTypes"] as? [String] == ["public.item"])
        #expect(entry["NSSendTypes"] == nil && entry["NSReturnTypes"] == nil)
        #expect((entry["NSRequiredContext"] as? [String: Any])?.isEmpty == true)
    }
}

/// The tour and the updater's question at launch.
@MainActor
struct FirstRunWindowsTests {
    final class Shown {
        var windows: [String] = []
    }

    func windows(_ shown: Shown) -> FirstRunWindows {
        FirstRunWindows(startUpdater: { shown.windows.append("updater") }, showTour: { shown.windows.append("tour") })
    }

    /// Waits for `count` windows, for up to 5 s on a busy machine.
    func wait(for count: Int, in shown: Shown) async throws {
        for _ in 0..<500 where shown.windows.count < count {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func anOrdinaryLaunchShowsThemAtOnce() {
        let shown = Shown()
        let launch = windows(shown)
        launch.launched(isOrdinaryLaunch: true)
        #expect(shown.windows == ["updater", "tour"])
        // A request later on changes nothing.
        launch.serviceRequested(updaterDelay: .zero)
        #expect(shown.windows == ["updater", "tour"])
    }

    @Test func aLaunchForAServiceRequestLeavesTheTourForLater() async throws {
        let shown = Shown()
        let launch = windows(shown)
        launch.launched(isOrdinaryLaunch: false, grace: .seconds(3600))
        #expect(shown.windows.isEmpty)
        launch.serviceRequested(updaterDelay: .milliseconds(1))
        try await wait(for: 1, in: shown)
        #expect(shown.windows == ["updater"])
    }

    @Test func aLaunchForSomethingElseShowsThemAfterAMoment() async throws {
        let shown = Shown()
        let launch = windows(shown)
        launch.launched(isOrdinaryLaunch: false, grace: .milliseconds(1))
        try await wait(for: 2, in: shown)
        #expect(shown.windows == ["updater", "tour"])
    }
}
