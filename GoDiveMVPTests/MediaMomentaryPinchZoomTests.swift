//
//  MediaMomentaryPinchZoomTests.swift
//  GoDiveMVPTests
//

import CoreGraphics
import Foundation
import Testing
@testable import GoDiveMVP

struct MediaMomentaryPinchZoomTests {
    @Test func mediaMomentaryPinchZoom_clampsScaleAndAnchorsAtThePinch() {
        #expect(MediaMomentaryPinchZoom.clampedScale(2.5) == 2.5)
        #expect(MediaMomentaryPinchZoom.clampedScale(0.4) == MediaMomentaryPinchZoom.minimumScale)
        #expect(MediaMomentaryPinchZoom.clampedScale(8) == MediaMomentaryPinchZoom.maximumScale)
        #expect(MediaMomentaryPinchZoom.clampedScale(.nan) == MediaMomentaryPinchZoom.identityScale)
        #expect(MediaMomentaryPinchZoom.minimumScale == 1)

        let anchor = MediaMomentaryPinchZoom.anchor(
            location: CGPoint(x: 30, y: 80),
            bounds: CGSize(width: 100, height: 200)
        )
        #expect(anchor.x == CGFloat(30) / CGFloat(100))
        #expect(anchor.y == CGFloat(80) / CGFloat(200))
        #expect(
            MediaMomentaryPinchZoom.anchor(
                location: CGPoint(x: -20, y: 500),
                bounds: CGSize(width: 100, height: 200)
            ) == MediaMomentaryPinchZoom.Anchor(x: 0, y: 1)
        )
        #expect(
            MediaMomentaryPinchZoom.anchor(
                location: CGPoint(x: 10, y: 10),
                bounds: .zero
            ) == .center
        )
        #expect(MediaMomentaryPinchZoom.unitAnchor(x: 1.4, y: -0.2) == MediaMomentaryPinchZoom.Anchor(x: 1, y: 0))
        #expect(MediaMomentaryPinchZoom.magnifiedScale(baseline: 2, magnification: 2) == 4)
        #expect(MediaMomentaryPinchZoom.magnifiedScale(baseline: 2, magnification: 0.1) == 1)
    }

    @Test func mediaMomentaryPinchZoom_holdsThePinchUntilItReturnsToIdentity() {
        let bounds = CGSize(width: 200, height: 100)
        let baseline = MediaMomentaryPinchZoom.PinchBaseline(
            scale: 1,
            offset: .zero,
            anchor: MediaMomentaryPinchZoom.Anchor(x: 1, y: 0.5)
        )
        let zoomed = MediaMomentaryPinchZoom.transform(
            baseline: baseline,
            magnification: 2,
            bounds: bounds
        )
        let anchorX = (baseline.anchor.x - 0.5) * bounds.width
        let before = anchorX * baseline.scale + baseline.offset.width
        let after = anchorX * zoomed.scale + zoomed.offset.width
        #expect(zoomed.scale == 2)
        #expect(zoomed.holdsZoom)
        #expect(before == after)
        #expect(
            MediaMomentaryPinchZoom.settled(zoomed) == zoomed
        )

        let held = MediaMomentaryPinchZoom.transform(
            baseline: MediaMomentaryPinchZoom.PinchBaseline(
                scale: zoomed.scale,
                offset: zoomed.offset,
                anchor: MediaMomentaryPinchZoom.Anchor(x: 0, y: 0.5)
            ),
            magnification: 1,
            bounds: bounds
        )
        #expect(held == zoomed)

        let panned = MediaMomentaryPinchZoom.panned(
            zoomed.offset,
            translation: CGSize(width: 1_000, height: -1_000),
            scale: zoomed.scale,
            bounds: bounds
        )
        let maxX = (zoomed.scale - 1) * bounds.width / 2
        let maxY = (zoomed.scale - 1) * bounds.height / 2
        #expect(panned.width == maxX)
        #expect(panned.height == -maxY)

        let released = MediaMomentaryPinchZoom.transform(
            baseline: MediaMomentaryPinchZoom.PinchBaseline(
                scale: zoomed.scale,
                offset: zoomed.offset,
                anchor: .center
            ),
            magnification: 0.2,
            bounds: bounds
        )
        #expect(released == .identity)
        #expect(MediaMomentaryPinchZoom.settled(released) == .identity)
    }

    @Test func mediaMomentaryPinchZoom_releaseSuppressesTheTrailingDrag() {
        var drag = MediaMomentaryPinchZoom.DragSuppression()
        drag.pinchBegan()
        #expect(!drag.appliesDragTranslation(now: 0))

        drag.pinchEnded(dragInProgress: false, now: 1)
        #expect(!drag.appliesDragTranslation(now: 1.05))
        let consumedAfterRelease = drag.consumeDragEndIfNeeded(now: 1.05)
        #expect(consumedAfterRelease)
        #expect(drag.appliesDragTranslation(now: 1 + MediaMomentaryPinchZoom.DragSuppression.tailWindow))

        drag.pinchBegan()
        drag.pinchEnded(dragInProgress: true, now: 5)
        #expect(!drag.appliesDragTranslation(now: 5.1))
        let consumedAfterDrag = drag.consumeDragEndIfNeeded(now: 5.1)
        #expect(consumedAfterDrag)
        #expect(drag.appliesDragTranslation(now: 6))
    }

    @Test func mediaMomentaryPinchZoom_ignoresTheTapThatEndsThePinch() {
        var tap = MediaMomentaryPinchZoom.TapGuard()
        tap.pinchBegan(now: 10)
        #expect(tap.shouldIgnoreTap(isPinchActive: false, now: 10.2))

        let endedAt: TimeInterval = 12
        tap.pinchEnded(now: endedAt)
        #expect(tap.shouldIgnoreTap(isPinchActive: false, now: endedAt + 0.1))
        #expect(
            !tap.shouldIgnoreTap(
                isPinchActive: false,
                now: endedAt + MediaMomentaryPinchZoom.TapGuard.window
            )
        )
    }
}
