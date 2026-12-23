import CoreML
import UIKit
import Vision

// 3D covers worked out on the iPhone itself: the same depth model the server runs (Depth Anything
// V2 small, Apple's Core ML build) looks at the album cover on the Neural Engine, and the depth map
// it gives is kept per album, so each cover is worked out once. No server needed.
enum OnDeviceDepth {
    static let settingKey = "onDevice3DCovers"

    private static let dir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("OnDeviceDepth", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static let model: VNCoreMLModel? = {
        guard let url = Bundle.main.url(forResource: "DepthAnythingV2SmallF16INT8", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        guard let ml = try? MLModel(contentsOf: url, configuration: config) else { return nil }
        return try? VNCoreMLModel(for: ml)
    }()

    // The cover and its depth map (white = near), or nil when the cover can't be had.
    static func pair(albumhash: String, image: String) async -> (cover: UIImage, depth: UIImage)? {
        guard !image.isEmpty else { return nil }
        let urls = ["original", "large", "medium"].compactMap { API.shared.img(image, size: $0) }
        guard let data = await ImageDiskCache.fetch(urls, token: API.shared.token, timeout: 8) else { return nil }
        let safe = albumhash.filter { $0.isLetter || $0.isNumber }
        let file = dir.appendingPathComponent("\(safe)-depth.png")
        return await Task.detached(priority: .utility) { () -> (UIImage, UIImage)? in
            guard let cover = UIImage(data: data) else { return nil }
            if let saved = UIImage(contentsOfFile: file.path) { return (cover, saved) }
            guard let depth = estimate(cover) else { return nil }
            try? depth.pngData()?.write(to: file, options: .atomic)
            return (cover, depth)
        }.value
    }

    private static func estimate(_ cover: UIImage) -> UIImage? {
        guard let model, let cg = cover.cgImage else { return nil }
        let request = VNCoreMLRequest(model: model)
        // Stretched into the model's 518 × 392; the shader reads the map in 0…1 coordinates, so the
        // stretch undoes itself.
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
        guard (try? handler.perform([request])) != nil,
              let buffer = (request.results?.first as? VNPixelBufferObservation)?.pixelBuffer else { return nil }
        return grayscale(buffer)
    }

    // The model's relative depth, spread over 0…255 between its 2nd and 98th percentile, like the
    // server's maps, so one stray pixel doesn't flatten the rest.
    private static func grayscale(_ buffer: CVPixelBuffer) -> UIImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var values = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let line = base.advanced(by: y * row)
            for x in 0..<w {
                switch format {
                case kCVPixelFormatType_OneComponent16Half:
                    values[y * w + x] = Float(line.assumingMemoryBound(to: Float16.self)[x])
                case kCVPixelFormatType_OneComponent32Float:
                    values[y * w + x] = line.assumingMemoryBound(to: Float.self)[x]
                case kCVPixelFormatType_OneComponent8:
                    values[y * w + x] = Float(line.assumingMemoryBound(to: UInt8.self)[x])
                default:
                    return nil
                }
            }
        }
        let sorted = values.sorted()
        let lo = sorted[sorted.count * 2 / 100], hi = sorted[sorted.count * 98 / 100]
        let span = max(hi - lo, 1e-6)
        var bytes = values.map { UInt8(min(max(($0 - lo) / span, 0), 1) * 255) }
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let img = ctx.makeImage() else { return nil }
        return UIImage(cgImage: img)
    }
}
