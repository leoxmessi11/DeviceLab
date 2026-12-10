import UIKit

/// Compares two screenshots by scaling both to the same small grayscale grid
/// and measuring the average pixel difference (0 = identical, 100 = inverse).
enum ImageDiff {
    static func percentDifference(_ a: UIImage, _ b: UIImage, width: Int = 72, height: Int = 160) -> Double? {
        guard let pa = grayscale(a, width: width, height: height),
              let pb = grayscale(b, width: width, height: height), pa.count == pb.count, !pa.isEmpty else { return nil }
        var total = 0
        for i in 0..<pa.count { total += abs(Int(pa[i]) - Int(pb[i])) }
        return (Double(total) / Double(pa.count * 255)) * 100
    }

    private static func grayscale(_ image: UIImage, width: Int, height: Int) -> [UInt8]? {
        guard let cg = image.cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let ok: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? pixels : nil
    }
}
