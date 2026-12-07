import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

enum FlowingLightPaletteBuilder {
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Each of the 3×3 mesh colors comes from the same part of the cover. Not the plain average of
    // that part, which turned a blue sky with a face in it into grey-brown: the color that covers
    // most of it, the way Material's color scoring weighs colors by how much area they fill.
    static func palette(from image: UIImage) -> ArtworkFlowingLightPalette {
        guard let ci = CIImage(image: image) else { return .fallback }
        let prepared = downsampled(ci)
        let extent = prepared.extent.integral
        guard !extent.isEmpty, !extent.isInfinite else { return .fallback }

        let side = 48
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let scaled = prepared.transformed(by: CGAffineTransform(
            scaleX: CGFloat(side) / extent.width, y: CGFloat(side) / extent.height)
            .translatedBy(x: -extent.minX, y: -extent.minY))
        context.render(scaled, toBitmap: &px, rowBytes: side * 4,
                       bounds: CGRect(x: 0, y: 0, width: side, height: side),
                       format: .RGBA8, colorSpace: colorSpace)

        let dimension = ArtworkFlowingLightPalette.gridDimension
        let cell = side / dimension
        var colors: [SIMD3<Double>] = []
        for row in 0 ..< dimension {
            for column in 0 ..< dimension {
                var pixels: [SIMD3<Double>] = []
                // Bitmap rows run top to bottom, like the mesh rows.
                for y in (row * cell) ..< ((row + 1) * cell) {
                    for x in (column * cell) ..< ((column + 1) * cell) {
                        let i = (y * side + x) * 4
                        pixels.append(SIMD3(Double(px[i]), Double(px[i + 1]), Double(px[i + 2])) / 255)
                    }
                }
                colors.append(dominant(pixels))
            }
        }
        return ArtworkFlowingLightPalette(colorsRGB: colors)
    }

    // The mean of the hue that fills the most of the pixels (weighted a little by how colorful it
    // is); grey and near-black areas count as one more "hue".
    private static func dominant(_ pixels: [SIMD3<Double>]) -> SIMD3<Double> {
        let buckets = 12
        var weight = [Double](repeating: 0, count: buckets + 1)
        var sum = [SIMD3<Double>](repeating: .zero, count: buckets + 1)
        for p in pixels {
            let hsv = FlowingLightHSV(p)
            let k = hsv.saturation < 0.15 || hsv.value < 0.12
                ? buckets
                : min(Int(hsv.hue * Double(buckets)), buckets - 1)
            let w = k == buckets ? 0.6 : 0.6 + hsv.saturation
            weight[k] += w
            sum[k] += p * w
        }
        // Neighboring hues belong together.
        var best = 0, bestScore = -1.0
        for k in 0 ... buckets {
            let near = k == buckets ? 0 : 0.5 * (weight[(k + buckets - 1) % buckets] + weight[(k + 1) % buckets])
            if weight[k] + near > bestScore { bestScore = weight[k] + near; best = k }
        }
        guard weight[best] > 0 else { return SIMD3(0.5, 0.5, 0.5) }
        return sum[best] / weight[best]
    }

    private static func downsampled(_ image: CIImage) -> CIImage {
        let maximumDimension = max(image.extent.width, image.extent.height)
        guard maximumDimension > 160 else { return image }

        let scale = 160 / maximumDimension
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image
        filter.scale = Float(scale)
        filter.aspectRatio = 1
        return filter.outputImage ?? image
    }

    private static func averageColor(of image: CIImage, extent: CGRect) -> SIMD3<Double> {
        let filter = CIFilter.areaAverage()
        filter.inputImage = image
        filter.extent = extent
        guard let outputImage = filter.outputImage else {
            return SIMD3<Double>(0.5, 0.5, 0.5)
        }

        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            outputImage,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )

        return SIMD3<Double>(
            Double(pixel[0]) / 255,
            Double(pixel[1]) / 255,
            Double(pixel[2]) / 255
        )
    }
}
