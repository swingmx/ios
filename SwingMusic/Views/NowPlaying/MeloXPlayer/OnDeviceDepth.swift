import AVFoundation
import CoreImage
import CoreML
import Metal
import MetalKit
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
        let file = dir.appendingPathComponent("\(safe)-depth2.png")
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
        guard let raw = grayscale(buffer) else { return nil }
        return refine(raw, guide: cg)
    }

    private static let context = CIContext()

    // The model's map is coarse (518 × 392): stretched over the cover its edges come out in steps,
    // and every step shows as a doubled, pulled-out outline when the phone tilts. Like the server,
    // it is brought up to 1024 × 1024 and its edges laid onto the cover's own (a guided filter).
    private static func refine(_ depth: CGImage, guide: CGImage) -> UIImage? {
        let side: CGFloat = 1024
        let d = CIImage(cgImage: depth)
        let g = CIImage(cgImage: guide)
        let up = d.transformed(by: CGAffineTransform(scaleX: side / d.extent.width, y: side / d.extent.height))
        let gu = g.transformed(by: CGAffineTransform(scaleX: side / g.extent.width, y: side / g.extent.height))
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        guard let f = CIFilter(name: "CIGuidedFilter") else { return UIImage(cgImage: depth) }
        f.setValue(up.clampedToExtent().cropped(to: rect), forKey: kCIInputImageKey)
        f.setValue(gu.clampedToExtent().cropped(to: rect), forKey: "inputGuideImage")
        f.setValue(16, forKey: "inputRadius")
        f.setValue(0.004, forKey: "inputEpsilon")
        guard let out = f.outputImage?.cropped(to: rect),
              let cg = context.createCGImage(out, from: rect, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        else { return UIImage(cgImage: depth) }
        return UIImage(cgImage: cg)
    }

    // The model's relative depth, spread over 0…255 between its 2nd and 98th percentile, like the
    // server's maps, so one stray pixel doesn't flatten the rest.
    private static func grayscale(_ buffer: CVPixelBuffer) -> CGImage? {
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
        return img
    }
}

// MARK: - Lock screen video

extension OnDeviceDepth {
    // The tall (3:4) moving cover for the lock screen, made on the iPhone like the server's
    // motion_render.py: 768 × 1024, 12 seconds that loop, the eye drifting slowly so near parts of
    // the cover move against far ones. Drawn by the GPU, written once per album.
    static func lockScreenVideo(albumhash: String, image: String) async -> URL? {
        let safe = albumhash.filter { $0.isLetter || $0.isNumber }
        guard !safe.isEmpty else { return nil }
        let file = dir.appendingPathComponent("\(safe)-lock2.mp4")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let made = await pair(albumhash: albumhash, image: image),
              let cover = made.cover.cgImage, let depth = made.depth.cgImage else { return nil }
        return await Task.detached(priority: .utility) { () -> URL? in
            let tmp = dir.appendingPathComponent("\(safe)-\(UUID().uuidString).mp4")
            guard LockVideoRenderer.render(cover: cover, depth: depth, to: tmp) else {
                try? FileManager.default.removeItem(at: tmp)
                return nil
            }
            try? FileManager.default.removeItem(at: file)
            guard (try? FileManager.default.moveItem(at: tmp, to: file)) != nil else { return nil }
            return file
        }.value
    }
}

private enum LockVideoRenderer {
    static let width = 768, height = 1024, fps: Int32 = 30, seconds = 12

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct P { float2 shift; float zoom; float pad; };
    kernel void parallax(texture2d<float, access::sample> cover [[texture(0)]],
                         texture2d<float, access::sample> depth [[texture(1)]],
                         texture2d<float, access::write> out [[texture(2)]],
                         constant P &p [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 o = (float2(gid) + 0.5) / float2(out.get_width(), out.get_height());
        // The middle 3:4 of the square cover, a little enlarged so the drift never shows an edge.
        float2 pos = float2(0.125 + o.x * 0.75, o.y);
        pos = (pos - 0.5) / p.zoom + 0.5;
        const int steps = 32;
        float prevD = 1.0;
        for (int i = 0; i < steps; i++) {
            float d = 1.0 - float(i) / float(steps - 1);
            float2 src = pos - p.shift * (d - 0.5);
            if (depth.sample(s, src).r >= d) {
                float lo = d, hi = prevD;
                for (int j = 0; j < 6; j++) {
                    float mid = 0.5 * (lo + hi);
                    if (depth.sample(s, pos - p.shift * (mid - 0.5)).r >= mid) lo = mid; else hi = mid;
                }
                out.write(float4(cover.sample(s, pos - p.shift * (lo - 0.5)).rgb, 1), gid);
                return;
            }
            prevD = d;
        }
        out.write(float4(cover.sample(s, pos + p.shift * 0.5).rgb, 1), gid);
    }
    """

    static func render(cover: CGImage, depth: CGImage, to url: URL) -> Bool {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: source, options: nil),
              let fn = lib.makeFunction(name: "parallax"),
              let pipeline = try? device.makeComputePipelineState(function: fn) else { return false }
        let loader = MTKTextureLoader(device: device)
        let opts: [MTKTextureLoader.Option: Any] = [.SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue]
        guard let coverTex = try? loader.newTexture(cgImage: cover, options: opts),
              let depthTex = try? loader.newTexture(cgImage: depth, options: opts) else { return false }

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let cache else { return false }

        let frames = Int(fps) * seconds
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { usleep(2000) }
            guard let pool = adaptor.pixelBufferPool else { return false }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let pb else { return false }
            var cvTex: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, .bgra8Unorm, width, height, 0, &cvTex)
            guard let cvTex, let outTex = CVMetalTextureGetTexture(cvTex),
                  let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return false }
            // One slow loop: a sideways drift with a smaller up-and-down figure eight.
            let a = Float(i) / Float(frames) * 2 * .pi
            let p: [Float] = [0.034 * sin(a), 0.018 * sin(2 * a), 1.05, 0]
            enc.setComputePipelineState(pipeline)
            enc.setTexture(coverTex, index: 0)
            enc.setTexture(depthTex, index: 1)
            enc.setTexture(outTex, index: 2)
            p.withUnsafeBytes { enc.setBytes($0.baseAddress!, length: 16, index: 0) }
            let tg = MTLSize(width: 16, height: 16, depth: 1)
            enc.dispatchThreadgroups(MTLSize(width: (width + 15) / 16, height: (height + 15) / 16, depth: 1), threadsPerThreadgroup: tg)
            enc.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps)) else { return false }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return writer.status == .completed
    }
}
