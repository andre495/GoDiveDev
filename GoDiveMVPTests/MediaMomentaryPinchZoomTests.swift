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
