/// Premultiplied RGBA samples from one icon. During a Space switch the capture
/// service can return a flat background with a perfectly valid alpha channel.
enum IconPixels: Equatable {
    case empty, template, original

    init(_ bytes: UnsafeBufferPointer<UInt8>, capture: Bool) {
        guard !bytes.isEmpty, bytes.count.isMultiple(of: 4) else {
            self = .empty
            return
        }
        var low = SIMD4<UInt8>(repeating: 255)
        var high = SIMD4<UInt8>(repeating: 0)
        var colored = false
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let pixel = SIMD4(bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3])
            low = pointwiseMin(low, pixel)
            high = pointwiseMax(high, pixel)
            if pixel.w > 24 && max(pixel.x, pixel.y, pixel.z) - min(pixel.x, pixel.y, pixel.z) > 12 {
                colored = true
            }
        }
        // Solid colors are valid app icons. Only require detail for status-window captures.
        if high.w <= 24 || (capture && (high.w < 64 || (high &- low).max() < 16)) {
            self = .empty
        } else {
            self = !colored && low.w <= 24 ? .template : .original
        }
    }
}
