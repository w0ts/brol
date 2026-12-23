import Foundation

/// A point of a stroke; y grows downwards, as screen events report it.
struct GesturePoint: Codable, Equatable, Sendable {
    let x: Double
    let y: Double

    func distance(to other: GesturePoint) -> Double {
        hypot(other.x - x, other.y - y)
    }
}

/// Template matching after Protractor (Li, CHI 2010): a stroke becomes a unit vector of evenly spaced
/// points around its centre, and strokes are compared by the angle between those vectors. It keeps the
/// drawing direction and the aspect ratio, and forgives only a small tilt.
struct Recognizer: Sendable {
    struct Match: Sendable {
        let gesture: Gesture
        /// The angle between stroke and template, in radians; 0 is the same shape.
        let distance: Double
    }

    static let sampleCount = 64
    /// Strokes shorter than this, in points, are not gestures.
    static let minimumLength = 30.0
    /// The largest angle that still counts as a match.
    static let threshold = 0.34
    static let tilt = 12.0 * .pi / 180

    private let templates: [(gesture: Gesture, vector: [Double])]

    init(gestures: [Gesture]) {
        templates = gestures.filter(\.isEnabled).flatMap { gesture in
            gesture.templates.compactMap { points in Self.vector(points).map { (gesture, $0) } }
        }
    }

    var isEmpty: Bool { templates.isEmpty }

    /// The closest gesture, or nil when none is close enough.
    func match(_ points: [GesturePoint], within limit: Double = Recognizer.threshold) -> Match? {
        guard let stroke = Self.vector(points) else { return nil }
        let best = templates
            .map { Match(gesture: $0.gesture, distance: Self.distance($0.vector, stroke)) }
            .min { $0.distance < $1.distance }
        return best.flatMap { $0.distance <= limit ? $0 : nil }
    }

    static func distance(_ template: [Double], _ stroke: [Double]) -> Double {
        var dot = 0.0
        var cross = 0.0
        for index in stride(from: 0, to: min(template.count, stroke.count), by: 2) {
            dot += template[index] * stroke[index] + template[index + 1] * stroke[index + 1]
            cross += template[index] * stroke[index + 1] - template[index + 1] * stroke[index]
        }
        let angle = min(max(atan2(cross, dot), -tilt), tilt)
        return acos(min(max(dot * cos(angle) + cross * sin(angle), -1), 1))
    }

    static func vector(_ points: [GesturePoint]) -> [Double]? {
        guard length(points) >= minimumLength else { return nil }
        let samples = resample(points, to: sampleCount)
        let centerX = samples.reduce(0) { $0 + $1.x } / Double(samples.count)
        let centerY = samples.reduce(0) { $0 + $1.y } / Double(samples.count)
        let flat = samples.flatMap { [$0.x - centerX, $0.y - centerY] }
        let norm = flat.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norm > 0 ? flat.map { $0 / norm } : nil
    }

    static func length(_ points: [GesturePoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    /// `count` points spaced evenly along the stroke.
    static func resample(_ points: [GesturePoint], to count: Int) -> [GesturePoint] {
        guard let first = points.first, let last = points.last, count > 1 else { return points }
        let step = length(points) / Double(count - 1)
        var result = [first]
        var covered = 0.0
        var previous = first
        for point in points.dropFirst() {
            var segment = previous.distance(to: point)
            while segment > 0, covered + segment >= step, result.count < count {
                let t = (step - covered) / segment
                previous = GesturePoint(x: previous.x + (point.x - previous.x) * t, y: previous.y + (point.y - previous.y) * t)
                result.append(previous)
                segment = previous.distance(to: point)
                covered = 0
            }
            covered += segment
            previous = point
        }
        // Rounding can leave the last sample out.
        return result + Array(repeating: last, count: count - result.count)
    }
}
