import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import ImageIO

/// Read-only ANT values embedded in the 5-inch Ninebot video stream for the E80 theme.
/// The instrument reads the corresponding pixel cells before drawing its native status bars.
struct NinebotBMSTelemetry: Equatable, Sendable {
    static let marker: UInt8 = 0xB2
    static let version: UInt8 = 0x10

    let isValid: Bool
    let voltageCentiVolts: UInt16
    let currentDeciAmps: Int16
    let powerWatts: Int32
    private let sampledAt: TimeInterval

    init(reading: ANTBMSReading?, sampledAt: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.sampledAt = sampledAt
        guard let reading, reading.family == .ant,
              reading.available.isSuperset(of: ["voltage", "current", "power"]),
              reading.voltage.isFinite, (0.01...650).contains(reading.voltage),
              reading.current.isFinite,
              let power = Int32(exactly: reading.power) else {
            isValid = false
            voltageCentiVolts = 0
            currentDeciAmps = 0
            powerWatts = 0
            return
        }
        let voltage = (reading.voltage * 100).rounded()
        let current = (reading.current * 10).rounded()
        guard voltage > 0, voltage <= Double(UInt16.max),
              current >= Double(Int16.min), current <= Double(Int16.max) else {
            isValid = false
            voltageCentiVolts = 0
            currentDeciAmps = 0
            powerWatts = 0
            return
        }
        isValid = true
        voltageCentiVolts = UInt16(voltage)
        currentDeciAmps = Int16(current)
        powerWatts = power
    }

    var packet: [UInt8] { packet(at: ProcessInfo.processInfo.systemUptime) }

    func packet(at now: TimeInterval) -> [UInt8] {
        let valid = isValid && sampledAt.isFinite && now >= sampledAt && now - sampledAt <= 5
        var bytes: [UInt8] = [Self.marker, Self.version | (valid ? 1 : 0)]
        let voltage = valid ? voltageCentiVolts : 0
        let current = UInt16(bitPattern: valid ? currentDeciAmps : 0)
        let power = UInt32(bitPattern: valid ? powerWatts : 0)
        bytes.append(UInt8(truncatingIfNeeded: voltage))
        bytes.append(UInt8(truncatingIfNeeded: voltage >> 8))
        bytes.append(UInt8(truncatingIfNeeded: current))
        bytes.append(UInt8(truncatingIfNeeded: current >> 8))
        for shift in stride(from: 0, through: 24, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: power >> shift))
        }
        bytes.append(Self.crc8(bytes))
        return bytes
    }

    static func crc8<S: Sequence>(_ bytes: S) -> UInt8 where S.Element == UInt8 {
        bytes.reduce(UInt8(0)) { partial, byte in
            var crc = partial ^ byte
            for _ in 0..<8 {
                crc = crc & 0x80 == 0 ? crc &<< 1 : (crc &<< 1) ^ 0x07
            }
            return crc
        }
    }
}

/// Shared canvas for Ninebot JPEG and Ninebot/ZEEHO H.264 outputs. Used only on the output queue.
final class InstrumentVideoCanvas {
    private var bmsImage: CGImage?
    private var bmsOverlay: CIImage?
    private var bmsConfiguration = ANTBMSCardConfiguration()
    private var compositor: CIContext?
    private let pixelScaler = SoftwarePixelBufferScaler()
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var bufferPool: CVPixelBufferPool?
    private var bufferPoolSize = (0, 0)
    private var scaledOverlay: CGImage?
    private var scaledOverlaySourceID: ObjectIdentifier?
    private var scaledOverlaySize = (0, 0)
    private var cachedJPEG: Data?
    private var cachedBounds: CGRect?

    func setBMSOverlay(_ image: CGImage?, configuration: ANTBMSCardConfiguration) {
        let nextID = image.map { ObjectIdentifier($0 as AnyObject) }
        if nextID != scaledOverlaySourceID {
            scaledOverlay = nil
            scaledOverlaySourceID = nil
            scaledOverlaySize = (0, 0)
        }
        bmsImage = image
        bmsOverlay = image.map { CIImage(cgImage: $0) }
        bmsConfiguration = configuration
        cachedJPEG = nil
    }

    func reset() {
        bmsImage = nil
        bmsOverlay = nil
        scaledOverlay = nil
        scaledOverlaySourceID = nil
        scaledOverlaySize = (0, 0)
        bufferPool = nil
        bufferPoolSize = (0, 0)
        cachedJPEG = nil
        cachedBounds = nil
        compositor?.clearCaches()
        compositor = nil
    }

    private func ensureCompositor() -> CIContext {
        if let compositor { return compositor }
        let created = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
        compositor = created
        return created
    }

    func jpeg(_ image: CVPixelBuffer, in bounds: CGRect, refresh: Bool) -> Data? {
        if refresh || cachedJPEG == nil || cachedBounds != bounds {
            let context = ensureCompositor()
            cachedJPEG = autoreleasepool {
                context.jpegRepresentation(of: jpegCanvas(image, in: bounds),
                    colorSpace: colorSpace,
                    options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8])
            }
            cachedBounds = bounds
        }
        return cachedJPEG
    }

    func boundedJPEG(_ image: CVPixelBuffer, in bounds: CGRect, refresh: Bool,
                     byteLimit: Int, qualities: [CGFloat]) -> Data? {
        if !refresh, let cachedJPEG, cachedBounds == bounds, cachedJPEG.count <= byteLimit {
            return cachedJPEG
        }
        cachedJPEG = nil
        cachedBounds = bounds
        let context = ensureCompositor()
        return autoreleasepool {
            let canvas = fittedCanvas(image, in: bounds)
            for quality in qualities {
                if let data = context.jpegRepresentation(of: canvas, colorSpace: colorSpace,
                    options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]),
                   !data.isEmpty, data.count <= byteLimit {
                    cachedJPEG = data
                    return data
                }
            }
            return nil
        }
    }

    private enum CanvasError: LocalizedError {
        case allocation(CVReturn)
        var errorDescription: String? {
            switch self { case .allocation(let status): "无法分配仪表缩放画面（\(status)）" }
        }
    }

    private func makeBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        if bufferPool == nil || bufferPoolSize != (width, height) {
            var pool: CVPixelBufferPool?
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                kCVPixelBufferMetalCompatibilityKey: true
            ]
            let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
            guard status == kCVReturnSuccess, let pool else { throw CanvasError.allocation(status) }
            bufferPool = pool
            bufferPoolSize = (width, height)
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, bufferPool!, &buffer)
        guard status == kCVReturnSuccess, let buffer else { throw CanvasError.allocation(status) }
        return buffer
    }

    func fittedImage(_ image: CVPixelBuffer, width: Int, height: Int,
                     telemetrySignal: NinebotBMSTelemetry? = nil) throws -> CVPixelBuffer {
        let sourceWidth = CVPixelBufferGetWidth(image)
        let sourceHeight = CVPixelBufferGetHeight(image)
        if bmsOverlay == nil, telemetrySignal == nil, sourceWidth == width, sourceHeight == height { return image }
        if bmsOverlay == nil, telemetrySignal == nil,
           let scaled = try pixelScaler.aspectFit(image, width: width, height: height) { return scaled }
        let buffer = try makeBuffer(width: width, height: height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        // Fast path for 1:1 32BGRA frames: copy pixels directly, alpha-blend the optional
        // BMS card, and add the small E80 telemetry signal without rasterizing the full frame.
        if sourceWidth == width, sourceHeight == height,
           CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
           !CVPixelBufferIsPlanar(image),
           (bmsImage != nil || telemetrySignal != nil),
           compositeDirect(source: image, destination: buffer, overlay: bmsImage, in: bounds) {
            if let telemetrySignal { writeTelemetrySignal(telemetrySignal, into: buffer, width: width, height: height) }
            return buffer
        }
        let context = ensureCompositor()
        autoreleasepool {
            context.render(fittedCanvas(image, in: bounds), to: buffer, bounds: bounds, colorSpace: colorSpace)
        }
        if let telemetrySignal { writeTelemetrySignal(telemetrySignal, into: buffer, width: width, height: height) }
        return buffer
    }

    private func jpegCanvas(_ image: CVPixelBuffer, in bounds: CGRect) -> CIImage {
        if bmsOverlay == nil {
            do {
                if let scaled = try pixelScaler.aspectFit(image, width: Int(bounds.width), height: Int(bounds.height)) {
                    return CIImage(cvPixelBuffer: scaled)
                }
            } catch { }
        }
        return fittedCanvas(image, in: bounds)
    }

    private func preparedOverlay(_ overlay: CGImage, width: Int, height: Int) -> CGImage? {
        let sourceID = ObjectIdentifier(overlay as AnyObject)
        if let scaledOverlay, scaledOverlaySourceID == sourceID, scaledOverlaySize == (width, height) {
            return scaledOverlay
        }
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(overlay, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let created = context.makeImage() else { return nil }
        scaledOverlay = created
        scaledOverlaySourceID = sourceID
        scaledOverlaySize = (width, height)
        return created
    }

    private func compositeDirect(source: CVPixelBuffer, destination: CVPixelBuffer, overlay: CGImage?, in bounds: CGRect) -> Bool {
        autoreleasepool {
            guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return false }
            defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
            guard CVPixelBufferLockBaseAddress(destination, []) == kCVReturnSuccess else { return false }
            defer { CVPixelBufferUnlockBaseAddress(destination, []) }
            guard let srcBase = CVPixelBufferGetBaseAddress(source),
                  let dstBase = CVPixelBufferGetBaseAddress(destination) else { return false }
            let width = Int(bounds.width)
            let height = Int(bounds.height)
            let srcRowBytes = CVPixelBufferGetBytesPerRow(source)
            let dstRowBytes = CVPixelBufferGetBytesPerRow(destination)
            let copyBytes = width * 4
            guard width > 0, height > 0, srcRowBytes >= copyBytes, dstRowBytes >= copyBytes else { return false }
            if srcRowBytes == dstRowBytes {
                memcpy(dstBase, srcBase, dstRowBytes * height)
            } else {
                for row in 0..<height {
                    memcpy(dstBase.advanced(by: row * dstRowBytes),
                           srcBase.advanced(by: row * srcRowBytes),
                           copyBytes)
                }
            }
            guard let overlay else { return true }
            let rawFrame = bmsConfiguration.overlayFrame(in: bounds, imageSize: CGSize(width: overlay.width, height: overlay.height))
            guard rawFrame.width >= 1, rawFrame.height >= 1 else { return true }
            let overlayWidth = max(1, Int(rawFrame.width.rounded()))
            let overlayHeight = max(1, Int(rawFrame.height.rounded()))
            guard overlayWidth <= width, overlayHeight <= height,
                  let prepared = preparedOverlay(overlay, width: overlayWidth, height: overlayHeight) else { return false }
            let drawX = min(max(0, Int(rawFrame.minX.rounded())), width - overlayWidth)
            let drawY = min(max(0, Int(rawFrame.minY.rounded())), height - overlayHeight)
            let subBase = dstBase.advanced(by: drawY * dstRowBytes + drawX * 4)
            let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard let context = CGContext(
                data: subBase,
                width: overlayWidth,
                height: overlayHeight,
                bitsPerComponent: 8,
                bytesPerRow: dstRowBytes,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return false }
            context.interpolationQuality = .none
            context.draw(prepared, in: CGRect(x: 0, y: 0, width: overlayWidth, height: overlayHeight))
            return true
        }
    }

    private func writeTelemetrySignal(_ signal: NinebotBMSTelemetry, into buffer: CVPixelBuffer, width: Int, height: Int) {
        // Two rows of 16x16 monochrome cells fit in the E80's native bottom status bar.
        // That bar hides the cells from view while the decoded CarPlay pixels remain readable.
        let cellSize = 16, columns = 44, startX = 64, startY = 448
        guard width == 848, height == 480,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard rowBytes >= width * 4 else { return }
        let bytes = signal.packet
        for bitIndex in 0..<(bytes.count * 8) {
            let bit = bytes[bitIndex / 8] & (1 << (7 - bitIndex % 8)) != 0
            let x = startX + (bitIndex % columns) * cellSize
            let y = startY + (bitIndex / columns) * cellSize
            let level: UInt8 = bit ? 235 : 16
            for dy in 0..<cellSize {
                let row = base.advanced(by: (y + dy) * rowBytes + x * 4)
                for dx in 0..<cellSize {
                    let pixel = row.advanced(by: dx * 4)
                    pixel.storeBytes(of: level, toByteOffset: 0, as: UInt8.self)
                    pixel.storeBytes(of: level, toByteOffset: 1, as: UInt8.self)
                    pixel.storeBytes(of: level, toByteOffset: 2, as: UInt8.self)
                    pixel.storeBytes(of: 255, toByteOffset: 3, as: UInt8.self)
                }
            }
        }
    }

    func fittedCanvas(_ image: CVPixelBuffer, in bounds: CGRect) -> CIImage {
        let source = CIImage(cvPixelBuffer: image)
        let canvas: CIImage
        if source.extent == bounds {
            canvas = source
        } else {
            let scale = min(bounds.width / source.extent.width, bounds.height / source.extent.height)
            let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let positioned = scaled.transformed(by: CGAffineTransform(
                translationX: (bounds.width - scaled.extent.width) / 2,
                y: (bounds.height - scaled.extent.height) / 2))
            canvas = positioned.composited(over: CIImage(color: .black)).cropped(to: bounds)
        }
        guard let bmsOverlay else { return canvas }
        return BMSVideoCompositor.composite(bmsOverlay, configuration: bmsConfiguration, over: canvas, in: bounds)
    }
}

/// Core Image uses bottom-left coordinates; the shared configuration returns a top-left frame.
enum BMSVideoCompositor {
    static func composite(_ overlay: CIImage?, configuration: ANTBMSCardConfiguration,
                          over canvas: CIImage, in bounds: CGRect) -> CIImage {
        guard let overlay else { return canvas }
        let frame = configuration.overlayFrame(in: bounds, imageSize: overlay.extent.size)
        guard frame.width > 0, frame.height > 0 else { return canvas }
        let normalized = overlay.transformed(by: CGAffineTransform(translationX: -overlay.extent.minX, y: -overlay.extent.minY))
        let scaled = normalized.transformed(by: CGAffineTransform(scaleX: frame.width / overlay.extent.width,
                                                                  y: frame.height / overlay.extent.height))
        let positioned = scaled.transformed(by: CGAffineTransform(translationX: frame.minX,
            y: bounds.maxY - (frame.maxY - bounds.minY)))
        return positioned.composited(over: canvas).cropped(to: bounds)
    }
}
