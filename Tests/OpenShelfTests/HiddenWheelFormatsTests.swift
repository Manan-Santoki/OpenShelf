import Foundation
import Testing
@testable import OpenShelf

/// Settings → Wheels → Convert wheel: formats hidden from each kind of
/// file's wheel.
struct HiddenWheelFormatsTests {
    private let photo = URL(fileURLWithPath: "/tmp/Photo.png")
    private let report = URL(fileURLWithPath: "/tmp/Report.pdf")

    /// Every tool installed, so every format the catalog knows turns up.
    private var everything: ExternalTools {
        let fake = URL(fileURLWithPath: "/nonexistent/tool")
        return ExternalTools(
            ffmpeg: fake, cwebp: fake, ffprobe: nil, libreOffice: fake, pandoc: fake, pdfEngine: fake,
            iWorkApps: Set(IWorkFormat.allCases), whisper: fake, whisperModel: fake, ebookConvert: fake
        )
    }

    /// The choices offered in Settings cover everything the catalog can put
    /// on a wheel, so nothing on a wheel is impossible to hide.
    @Test func choicesCoverTheCatalog() {
        let samples: [FileKind: [String]] = [
            .image: ["png", "jpg", "heic", "gif", "tiff", "webp", "bmp", "avif"],
            .pdf: ["pdf"],
            .document: ["docx", "doc", "txt", "md", "rtf", "html", "odt", "pages"],
            .spreadsheet: ["csv", "tsv", "xlsx", "xls", "ods", "numbers"],
            .presentation: ["pptx", "ppt", "odp", "key"],
            .video: ["mp4", "mov", "mkv", "webm", "avi"],
            .audio: ["mp3", "wav", "m4a", "ogg", "flac", "opus"],
            .subtitle: ["srt", "vtt", "ass", "ssa"],
            .ebook: ["epub", "mobi", "azw3"],
        ]
        #expect(Set(samples.keys) == Set(HiddenWheelFormats.kinds))
        for (kind, extensions) in samples {
            let choices = Set(HiddenWheelFormats.choices(for: kind))
            #expect(!choices.isEmpty && !choices.contains(.zip), "\(kind)")
            for ext in extensions {
                let url = URL(fileURLWithPath: "/nonexistent/Sample.\(ext)")
                #expect(FileKind(url: url) == kind, "\(ext)")
                let offered = Set(ConversionCatalog.formats(for: url, tools: everything)).subtracting(HiddenWheelFormats.alwaysShown)
                #expect(offered.isSubset(of: choices), "\(ext): \(offered.subtracting(choices))")
            }
        }
    }

    @Test func hiddenFormatsLeaveTheWheel() {
        var hidden = HiddenWheelFormats()
        hidden.setHidden(true, .avif, for: .image)
        hidden.setHidden(true, .bmp, for: .image)
        let catalog: [OutputFormat] = [.png, .jpg, .heic, .tiff, .avif, .bmp, .pdf, .docx, .zip]
        #expect(hidden.filter(catalog, for: [photo]) == [.png, .jpg, .heic, .tiff, .pdf, .docx, .zip])
        // Only for images: a PDF's wheel is untouched.
        #expect(hidden.filter([.docx, .jpg, .png, .zip], for: [report]) == [.docx, .jpg, .png, .zip])
        // Mixed files lose what's hidden for any of them.
        hidden.setHidden(true, .jpg, for: .pdf)
        #expect(hidden.filter([.jpg, .png, .zip], kinds: [.image, .pdf]) == [.png, .zip])
        #expect(hidden.count == 3)
        hidden.setHidden(false, .avif, for: .image)
        #expect(!hidden.isHidden(.avif, for: .image) && hidden.count == 2)
    }

    @Test func aWheelNeverLosesItsLastConversion() {
        var hidden = HiddenWheelFormats()
        for format in HiddenWheelFormats.choices(for: .subtitle) {
            hidden.setHidden(true, format, for: .subtitle)
        }
        // The last one can't be hidden.
        #expect(hidden.count == HiddenWheelFormats.choices(for: .subtitle).count - 1)
        let last = HiddenWheelFormats.choices(for: .subtitle).first { !hidden.isHidden($0, for: .subtitle) }
        #expect(last == HiddenWheelFormats.choices(for: .subtitle).last)
        #expect(!hidden.canHide(last!, for: .subtitle) && hidden.canHide(.vtt, for: .image) == false)

        // What a file is offered depends on what's installed: when everything
        // it would show is hidden, it shows them all rather than only ZIP.
        var images = HiddenWheelFormats()
        for format in [OutputFormat.png, .jpg, .heic, .tiff, .avif, .bmp, .pdf, .docx] {
            images.setHidden(true, format, for: .image)
        }
        #expect(!images.isHidden(.webp, for: .image))
        let withoutWebP: [OutputFormat] = [.png, .jpg, .heic, .tiff, .avif, .bmp, .pdf, .docx, .zip]
        #expect(images.filter(withoutWebP, for: [photo]) == withoutWebP)
        #expect(images.filter([.png, .webp, .zip], for: [photo]) == [.webp, .zip])
        // ZIP and friends are never hidden, and a ZIP-only wheel stays as it is.
        #expect(images.filter([.zip], for: [photo]) == [.zip])
        #expect(!images.canHide(.zip, for: .image))
        images.setHidden(true, .zip, for: .image)
        #expect(!images.isHidden(.zip, for: .image))
    }

    @Test func storesAndReadsBack() {
        var hidden = HiddenWheelFormats()
        hidden.setHidden(true, .avif, for: .image)
        hidden.setHidden(true, .wmv, for: .video)
        #expect(HiddenWheelFormats.decode(hidden.stored) == hidden)
        #expect(hidden.stored.contains(#""image":["avif"]"#))
        #expect(HiddenWheelFormats.decode(HiddenWheelFormats().stored) == HiddenWheelFormats())
    }

    @Test func nothingOrSomethingOddHidesNothingOdd() {
        #expect(HiddenWheelFormats.decode(nil) == HiddenWheelFormats())
        #expect(HiddenWheelFormats.decode("not json") == HiddenWheelFormats())
        #expect(HiddenWheelFormats.decode("[1]") == HiddenWheelFormats())
        // Unknown kinds and formats, ZIP, and formats a kind doesn't have are dropped.
        let odd = HiddenWheelFormats.decode(#"{"image":["avif","zip","mp3","nope"],"folder":["tar"],"toaster":["png"]}"#)
        var expected = HiddenWheelFormats()
        expected.setHidden(true, .avif, for: .image)
        #expect(odd == expected)
        // A kind with everything hidden would leave its wheel bare: ignored.
        #expect(HiddenWheelFormats.decode(#"{"subtitle":["txt","srt","vtt","ass","ttml"]}"#) == HiddenWheelFormats())
    }

    @MainActor
    @Test func preferencesKeepThem() throws {
        let suite = "OpenShelfTests.hiddenWheelFormats.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(Preferences(defaults: defaults).hiddenWheelFormats == HiddenWheelFormats())
        Preferences(defaults: defaults).hiddenWheelFormats.setHidden(true, .bmp, for: .image)
        #expect(Preferences(defaults: defaults).hiddenWheelFormats.isHidden(.bmp, for: .image))
        // Output settings are stored apart and unaffected.
        #expect(Preferences(defaults: defaults).output == .automatic)
    }

    @Test func everyKindHasATitleAndKey() {
        for kind in HiddenWheelFormats.kinds {
            #expect(kind.storageKey != nil && !kind.pluralTitle.isEmpty)
        }
        #expect(Set(HiddenWheelFormats.kinds.compactMap(\.storageKey)).count == HiddenWheelFormats.kinds.count)
    }
}
