import Testing
@testable import HerdieCore

private typealias V = ZoomGeometry.Vector
private let screen = V(400, 800)

@Test func fitsWideImagesToTheWidth() {
    #expect(ZoomGeometry.fitted(V(1200, 600), in: screen) == V(400, 200))
    #expect(ZoomGeometry.fitted(.zero, in: screen) == .zero)
}

@Test func dragStopsAtTheScaledImageEdges() {
    let content = V(400, 200)
    // 2x: 800 wide (200 spare each side), 400 tall (fits in 800: no vertical travel).
    #expect(ZoomGeometry.clamp(V(500, 90), scale: 2, content: content, container: screen) == V(200, 0))
    #expect(ZoomGeometry.clamp(V(-50, -10), scale: 2, content: content, container: screen) == V(-50, 0))
    #expect(ZoomGeometry.clamp(V(30, 30), scale: 1, content: content, container: screen) == .zero)
}

@Test func pinchKeepsTheAnchorPointStill() {
    let anchor = V(100, -50)
    let o = ZoomGeometry.anchored(.zero, baseScale: 1, scale: 2, anchor: anchor)
    #expect(o == V(-100, 50))
    // The content point that was under the anchor is drawn at content * 2 + offset = anchor.
    #expect(V(anchor.x * 2 + o.x, anchor.y * 2 + o.y) == anchor)
    #expect(ZoomGeometry.anchored(V(7, 7), baseScale: 2, scale: 2, anchor: anchor) == V(7, 7))
}
