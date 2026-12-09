import CoreGraphics
import Testing
@testable import OpenShelf

/// Crop to Subject: the crop around what Vision's saliency finds.
/// From djnesmith/OpenShelf b9382f1 (David NeSmith).
struct CropToSubjectTests {
    /// A plain light picture, with a red disc in `disc` (top-left origin) when given.
    private func picture(width: Int = 800, height: Int = 400, disc: CGRect? = nil) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let disc {
            context.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1))
            // Core Graphics draws from the bottom left.
            context.fillEllipse(in: CGRect(x: disc.minX, y: CGFloat(height) - disc.maxY, width: disc.width, height: disc.height))
        }
        return try #require(context.makeImage())
    }

    @Test func cropsAroundTheSubject() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 500)
        let subject = CGRect(x: 700, y: 200, width: 100, height: 100)
        // Free: the subject with a tenth around it.
        #expect(SmartCrop.crop(around: subject, ratio: nil, in: bounds) == CGRect(x: 690, y: 190, width: 120, height: 120))
        // 16:9 widens around it.
        let wide = SmartCrop.crop(around: subject, ratio: 16 / 9, in: bounds)
        #expect(wide.contains(subject) && abs(wide.width / wide.height - 16 / 9) < 0.02)
        // Too big a ratio for the bounds: the largest that fits, kept over the subject.
        let tall = SmartCrop.crop(around: CGRect(x: 900, y: 0, width: 100, height: 500), ratio: 9 / 16, in: bounds)
        #expect(tall.height == 500 && tall.maxX == 1000)
    }

    @Test func cropsAreWholePixelsInsideTheImage() {
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 480)
        let crop = SmartCrop.crop(around: CGRect(x: 600.4, y: 2.7, width: 39.1, height: 77.3), ratio: 4 / 3, in: bounds)
        #expect(bounds.contains(crop))
        #expect([crop.minX, crop.minY, crop.width, crop.height].allSatisfy { $0 == $0.rounded() })
    }

    @Test func visionFindsTheSubject() throws {
        let image = try picture(disc: CGRect(x: 560, y: 120, width: 160, height: 160))
        let subject = try #require(try SmartCrop.subject(in: image))
        #expect(subject.midX > 400)
        let crop = try #require(SmartCrop.crop(of: image, ratio: 1))
        #expect(crop.width == crop.height && crop.midX > 400)
        #expect(crop.width < CGFloat(image.width))
    }

    @Test func aPlainPictureHasNoSubject() throws {
        // Nothing stands out, so the crop stays as it was.
        let image = try picture()
        #expect(SmartCrop.crop(of: image, ratio: nil) == nil)
    }

    @Test func saysWhichImagesHadNoSubject() {
        #expect(SmartCrop.missingMessage(missing: 0, of: 3) == nil)
        #expect(SmartCrop.missingMessage(missing: 1, of: 1) == "No clear subject found, so the crop is unchanged.")
        #expect(SmartCrop.missingMessage(missing: 3, of: 3) == "No clear subject in any image, so the crops are unchanged.")
        #expect(SmartCrop.missingMessage(missing: 2, of: 5) == "No clear subject in 2 of 5 images; their crops are unchanged.")
    }
}
