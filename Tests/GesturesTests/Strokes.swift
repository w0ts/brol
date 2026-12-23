import Foundation
@testable import Gestures

/// Synthetic strokes through the given corners (y grows downwards, as on screen), with optional wobble.
func stroke(_ corners: [(Double, Double)], steps: Int = 20, wobble: Double = 0) -> [GesturePoint] {
    var points: [GesturePoint] = []
    for (from, to) in zip(corners, corners.dropFirst()) {
        for step in 0..<steps {
            let t = Double(step) / Double(steps)
            let jitter = wobble * sin(Double(points.count) * 1.7)
            points.append(GesturePoint(x: from.0 + (to.0 - from.0) * t + jitter, y: from.1 + (to.1 - from.1) * t - jitter))
        }
    }
    if let last = corners.last { points.append(GesturePoint(x: last.0, y: last.1)) }
    return points
}

func arc(from start: Double, to end: Double, radius: Double = 100, steps: Int = 40) -> [GesturePoint] {
    (0...steps).map { step in
        let angle = (start + (end - start) * Double(step) / Double(steps)) * .pi / 180
        return GesturePoint(x: 300 + radius * cos(angle), y: 300 + radius * sin(angle))
    }
}
