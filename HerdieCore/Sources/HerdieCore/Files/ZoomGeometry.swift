/// Pinch-zoom maths for an image fitted in a container and drawn at `scale` around the container's centre,
/// then moved by `offset`. Points are relative to the container's centre. (Plain doubles: no CoreGraphics here.)
public enum ZoomGeometry {
    public struct Vector: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
        public static let zero = Vector(0, 0)
    }

    /// The image's size when fitted (aspect-fit) in the container.
    public static func fitted(_ image: Vector, in container: Vector) -> Vector {
        guard image.x > 0, image.y > 0 else { return .zero }
        let s = min(container.x / image.x, container.y / image.y)
        return Vector(image.x * s, image.y * s)
    }

    /// `offset` kept so the scaled image never leaves a gap on a side it overflows; centred on a side it doesn't.
    public static func clamp(_ offset: Vector, scale: Double, content: Vector, container: Vector) -> Vector {
        let maxX = max(0, (content.x * scale - container.x) / 2)
        let maxY = max(0, (content.y * scale - container.y) / 2)
        return Vector(min(maxX, max(-maxX, offset.x)), min(maxY, max(-maxY, offset.y)))
    }

    /// The offset that keeps the point under `anchor` still while the scale goes from `baseScale` to `scale`.
    public static func anchored(_ baseOffset: Vector, baseScale: Double, scale: Double, anchor: Vector) -> Vector {
        guard baseScale > 0 else { return baseOffset }
        let k = scale / baseScale
        return Vector(anchor.x - (anchor.x - baseOffset.x) * k, anchor.y - (anchor.y - baseOffset.y) * k)
    }
}
