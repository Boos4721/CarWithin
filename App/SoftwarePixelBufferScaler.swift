import Accelerate
import CoreVideo
import Darwin
import Foundation

/// CPU-only BGRA scaler for instrument output. Each instance is confined to one output queue.
/// Keeps the output pool warm and uses vImage instead of rendering every resized frame through CI.
final class SoftwarePixelBufferScaler {
    private var pool: CVPixelBufferPool?
    private var dimensions = (0, 0)

    enum ScalingError: LocalizedError {
        case allocation(CVReturn)
        case lockFailed
        case scaleFailed(vImage_Error)

        var errorDescription: String? {
            switch self {
            case .allocation(let status): "无法创建缩放画面缓冲区（\(status)）"
            case .lockFailed: "无法锁定缩放画面缓冲区"
            case .scaleFailed(let status): "vImage 缩放失败（\(status)）"
            }
        }
    }

    /// Returns nil for unsupported source formats so the caller can use its Core Image fallback.
    func aspectFit(_ source: CVPixelBuffer, width: Int, height: Int) throws -> CVPixelBuffer? {
        guard width > 0, height > 0,
              CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA,
              !CVPixelBufferIsPlanar(source)
        else { return nil }
        let sourceWidth = CVPixelBufferGetWidth(source), sourceHeight = CVPixelBufferGetHeight(source)
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }
        if sourceWidth == width, sourceHeight == height { return source }

        let destination = try makeBuffer(width: width, height: height)
        let factor = min(Double(width) / Double(sourceWidth), Double(height) / Double(sourceHeight))
        let scaledWidth = min(width, max(1, Int((Double(sourceWidth) * factor).rounded())))
        let scaledHeight = min(height, max(1, Int((Double(sourceHeight) * factor).rounded())))
        let originX = (width - scaledWidth) / 2, originY = (height - scaledHeight) / 2
        guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { throw ScalingError.lockFailed }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(destination, []) == kCVReturnSuccess else { throw ScalingError.lockFailed }
        defer { CVPixelBufferUnlockBaseAddress(destination, []) }
        guard let sourceBase = CVPixelBufferGetBaseAddress(source),
              let destinationBase = CVPixelBufferGetBaseAddress(destination) else { throw ScalingError.lockFailed }

        let sourceRowBytes = CVPixelBufferGetBytesPerRow(source)
        let destinationRowBytes = CVPixelBufferGetBytesPerRow(destination)
        guard sourceRowBytes >= sourceWidth * 4, destinationRowBytes >= width * 4 else { throw ScalingError.lockFailed }
        // Clear only the letterbox. The scaled region is overwritten immediately by vImage.
        if originX > 0 || originY > 0 {
            var blackPixel: UInt32 = 0xFF00_0000
            for row in 0..<height {
                let address = destinationBase.advanced(by: row * destinationRowBytes)
                if row < originY || row >= originY + scaledHeight {
                    memset_pattern4(address, &blackPixel, width * 4)
                } else {
                    if originX > 0 { memset_pattern4(address, &blackPixel, originX * 4) }
                    let rightWidth = width - originX - scaledWidth
                    if rightWidth > 0 {
                        memset_pattern4(address.advanced(by: (originX + scaledWidth) * 4), &blackPixel, rightWidth * 4)
                    }
                }
            }
        }

        var sourceBuffer = vImage_Buffer(data: sourceBase,
            height: vImagePixelCount(sourceHeight), width: vImagePixelCount(sourceWidth), rowBytes: sourceRowBytes)
        var destinationBuffer = vImage_Buffer(data: destinationBase.advanced(by: originY * destinationRowBytes + originX * 4),
            height: vImagePixelCount(scaledHeight), width: vImagePixelCount(scaledWidth), rowBytes: destinationRowBytes)
        let status = vImageScale_ARGB8888(&sourceBuffer, &destinationBuffer, nil, vImage_Flags(kvImageHighQualityResampling))
        guard status == kvImageNoError else { throw ScalingError.scaleFailed(status) }
        return destination
    }

    private func makeBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        if pool == nil || dimensions != (width, height) {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                kCVPixelBufferPoolMinimumBufferCountKey: 3
            ]
            var created: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &created)
            guard status == kCVReturnSuccess, let created else { throw ScalingError.allocation(status) }
            pool = created
            dimensions = (width, height)
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool!, &buffer)
        guard status == kCVReturnSuccess, let buffer else { throw ScalingError.allocation(status) }
        return buffer
    }
}
