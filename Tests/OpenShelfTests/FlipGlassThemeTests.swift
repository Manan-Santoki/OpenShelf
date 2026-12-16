import CoreGraphics
import Testing
@testable import OpenShelf

struct FlipGlassThemeTests {
    @Test func hoverPopMovesOutwardAlongWedgeCenterAngle() {
        let pop = FlipGlassTheme.hoverPopDistance
        // 12 o'clock (0 rad) moves upward (-y in SwiftUI)
        let top = FlipGlassTheme.hoverPopOffset(angle: 0, isHighlighted: true, reduceMotion: false)
        #expect(abs(top.width) < 0.001)
        #expect(abs(top.height + pop) < 0.001)

        // 3 o'clock (pi/2) moves right (+x)
        let right = FlipGlassTheme.hoverPopOffset(angle: .pi / 2, isHighlighted: true, reduceMotion: false)
        #expect(abs(right.width - pop) < 0.001)
        #expect(abs(right.height) < 0.001)

        // 6 o'clock (pi) moves downward (+y)
        let bottom = FlipGlassTheme.hoverPopOffset(angle: .pi, isHighlighted: true, reduceMotion: false)
        #expect(abs(bottom.width) < 0.001)
        #expect(abs(bottom.height - pop) < 0.001)

        // 9 o'clock (3pi/2) moves left (-x)
        let left = FlipGlassTheme.hoverPopOffset(angle: 3 * .pi / 2, isHighlighted: true, reduceMotion: false)
        #expect(abs(left.width + pop) < 0.001)
        #expect(abs(left.height) < 0.001)
    }

    @Test func singleWedgeExpandsSymmetricallyInsteadOfDriftingOffCenter() {
        #expect(FlipGlassTheme.hoverPopOffset(angle: 0, wedgeCount: 1, isHighlighted: true, reduceMotion: false) == .zero)
        let scale = FlipGlassTheme.hoverPopScale(wedgeCount: 1, isHighlighted: true, reduceMotion: false)
        #expect(scale > 1.02 && scale < 1.06)
        #expect(FlipGlassTheme.hoverPopScale(wedgeCount: 1, isHighlighted: false, reduceMotion: false) == 1.0)
        #expect(FlipGlassTheme.hoverPopScale(wedgeCount: 1, isHighlighted: true, reduceMotion: true) == 1.0)
        #expect(FlipGlassTheme.hoverPopScale(wedgeCount: 6, isHighlighted: true, reduceMotion: false) == 1.0)

        let fullRing = RoundedAnnularSector(
            startAngle: -.pi,
            endAngle: .pi,
            innerRadius: WheelGeometry.innerRadius,
            outerRadius: WheelGeometry.outerRadius,
            gap: FlipGlassTheme.sliceGap,
            cornerRadius: FlipGlassTheme.sliceCornerRadius
        ).path(in: CGRect(x: 0, y: 0, width: WheelGeometry.panelSide, height: WheelGeometry.panelSide))
        let bounds = fullRing.boundingRect
        #expect(abs(bounds.width - WheelGeometry.outerRadius * 2) < 0.5)
        #expect(abs(bounds.height - WheelGeometry.outerRadius * 2) < 0.5)
    }

    @Test func sideWedgesWrapLongLabelsWithinRingThickness() {
        let six = WheelGeometry(wedgeCount: 6)
        let topWidth = six.horizontalLabelWidth(forWedge: 0)   // 12 o'clock
        let sideWidth = six.horizontalLabelWidth(forWedge: 4)  // 8 o'clock ("Copy Path")
        #expect(sideWidth < topWidth)
        #expect(sideWidth < WheelGeometry.outerRadius - WheelGeometry.innerRadius - 6)
        // "Copy Path" wraps cleanly onto two lines instead of crowding the slice edges.
        #expect(WedgeLabel.lines("Copy Path", size: 9, width: sideWidth) == ["COPY", "PATH"])
    }

    @Test func hoverPopIsZeroWhenIdleOrReduceMotion() {
        #expect(FlipGlassTheme.hoverPopOffset(angle: .pi / 4, isHighlighted: false, reduceMotion: false) == .zero)
        #expect(FlipGlassTheme.hoverPopOffset(angle: .pi / 4, isHighlighted: true, reduceMotion: true) == .zero)
    }

    @Test func dimensionsMatchFlipfileRingProportions() {
        #expect(WheelGeometry.outerRadius == 118)
        #expect(WheelGeometry.innerRadius == 57.6)
        #expect(FlipGlassTheme.coreIdleDiameter == 120)
        #expect(FlipGlassTheme.glassOpenDiameter == 246)
        #expect(FlipGlassTheme.sliceGap == 3)
        #expect(FlipGlassTheme.sliceCornerRadius == 7)
        #expect(FlipGlassTheme.hoverPopDistance == 5)
    }

    @Test func nativeGlassEasingMatchesFlipfileCurves() {
        #expect(abs(FlipGlassTheme.easeOutBack(0)) < 0.0001)
        #expect(abs(FlipGlassTheme.easeOutBack(1) - 1) < 0.0001)
        // easeOutBack overshoots past 1.0 before settling.
        #expect(FlipGlassTheme.easeOutBack(0.75) > 1.0)
        #expect(abs(FlipGlassTheme.easeInOutCubic(0)) < 0.0001)
        #expect(abs(FlipGlassTheme.easeInOutCubic(0.5) - 0.5) < 0.0001)
        #expect(abs(FlipGlassTheme.easeInOutCubic(1) - 1) < 0.0001)
    }

    @Test func poppedSliceRemainsWellInsideWheelPanelBounds() {
        let maxReach = WheelGeometry.outerRadius + FlipGlassTheme.hoverPopDistance
        #expect(maxReach * 2 < WheelGeometry.panelSide)
    }

    @Test func toastToneClassifiesExistingToastTypes() {
        #expect(ToastTone.classify(Toast(systemImage: "checkmark", title: "Saved as PNG")) == .success)
        #expect(ToastTone.classify(Toast(systemImage: "tray.full", title: "Added to shelf")) == .success)
        #expect(ToastTone.classify(Toast(systemImage: "exclamationmark.triangle", title: "Couldn’t save")) == .error)
        #expect(ToastTone.classify(Toast(systemImage: "nosign", title: "Nothing to do with these files")) == .error)
        #expect(ToastTone.classify(Toast(systemImage: "lock", title: "Allow OpenShelf to control Finder")) == .error)
        #expect(ToastTone.classify(Toast(systemImage: "qrcode", title: "No QR code found")) == .error)
        #expect(ToastTone.classify(Toast(systemImage: "info.circle", title: "No changes")) == .info)
        #expect(ToastTone.classify(Toast(systemImage: "puzzlepiece.extension", title: "MKV needs ffmpeg")) == .info)
        #expect(ToastTone.classify(Toast(systemImage: "arrow.triangle.2.circlepath", title: "Converting", progress: .determinate(0.5))) == .progress)
        #expect(ToastTone.classify(Toast(systemImage: "arrow.down.doc", title: "Fetching", progress: .indeterminate)) == .progress)
    }
}
