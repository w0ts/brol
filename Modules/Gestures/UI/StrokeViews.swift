import SwiftUI

/// A stroke scaled to fit, with a dot where it starts.
struct StrokePreview: View {
    let points: [GesturePoint]

    var body: some View {
        Canvas { context, size in
            guard let first = fitted(in: size).first else { return }
            var path = Path()
            path.addLines(fitted(in: size))
            context.stroke(path, with: .color(.pink), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: first.x - 3, y: first.y - 3, width: 6, height: 6)), with: .color(.pink))
        }
    }

    private func fitted(in size: CGSize) -> [CGPoint] {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return [] }
        let margin = 5.0
        let scale = min((size.width - 2 * margin) / max(maxX - minX, 1), (size.height - 2 * margin) / max(maxY - minY, 1))
        return points.map { point in
            CGPoint(
                x: size.width / 2 + (point.x - (minX + maxX) / 2) * scale,
                y: size.height / 2 + (point.y - (minY + maxY) / 2) * scale
            )
        }
    }
}

/// A box to draw a shape in, with any mouse button the view receives (the left one).
struct DrawingBox: View {
    @Binding var points: [GesturePoint]
    @State private var drawing = false

    var body: some View {
        Canvas { context, _ in
            var path = Path()
            path.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
            context.stroke(path, with: .color(.pink), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            if let first = points.first {
                context.fill(Path(ellipseIn: CGRect(x: first.x - 5, y: first.y - 5, width: 10, height: 10)), with: .color(.pink))
            }
        }
        .frame(height: 180)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .overlay { if points.isEmpty { Text("Drag here to draw the shape").foregroundStyle(.secondary) } }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let point = GesturePoint(x: value.location.x, y: value.location.y)
                    points = drawing ? points + [point] : [point]
                    drawing = true
                }
                .onEnded { _ in drawing = false }
        )
    }
}
