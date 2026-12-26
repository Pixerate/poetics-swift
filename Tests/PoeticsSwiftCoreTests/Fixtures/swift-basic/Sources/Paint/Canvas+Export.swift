extension Canvas {
  func exportPNG() throws -> Data {
    let data = Data()
    guard !data.isEmpty else {
      throw CocoaError(.fileWriteUnknown)
    }
    return data
  }
}
extension Color {
  static var brand: Color { Color(red: 0.9, green: 0.4, blue: 0.1) }
}
