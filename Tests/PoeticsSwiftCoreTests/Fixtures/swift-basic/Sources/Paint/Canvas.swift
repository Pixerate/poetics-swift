import CoreGraphics
/// A drawing surface that records strokes.
final class Canvas {
  private var strokes: [Stroke] = []
  var brush: Brush
  private let scale = 2.0


  func draw(_ stroke: Stroke, in rect: CGRect) {
    let width = clamp(stroke.width)
    guard width > 0 else { return }

    strokes.append(stroke)
    print(rect, scale)
  }

  func draw(_ stroke: Stroke) {
    draw(stroke, in: .zero)
  }

  private func reset() {
    strokes = []
  }
}

#if os(iOS)
func clamp(_ value: Double) -> Double {
  min(value, 100)
}
#else
func clamp(_ value: Double) -> Double {
  min(value, 500)
}
#endif
