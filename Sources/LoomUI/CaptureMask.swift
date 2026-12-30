import AppKit
import AVFoundation
import CoreMedia
import LoomCore

final class LoomCaptureMask: AVSampleBufferDisplayLayer {
    final class Request {
        weak var element: Element?
        init(element: Element) { self.element = element }
    }

    final class Placeholder: CALayer {
        override func action(forKey event: String) -> any CAAction? {
            NSNull()
        }
    }

    private static var requests: ArraySlice<(@MainActor () -> Void)?> = []
    private static var deliveryScheduled = false
    private static var requestKey = 0

    static var isAvailable: Bool {
        if #available(macOS 10.15, *) { return opaqueSample != nil }
        return false
    }

    static func enqueueRequest(_ request: @escaping @MainActor () -> Void) {
        requests.append(request)
        scheduleDelivery()
    }

    private static func scheduleDelivery() {
        guard !deliveryScheduled, !requests.isEmpty else { return }
        deliveryScheduled = true
        LoomImagePipeline.onMain {
            drainBatch()
            deliveryScheduled = false
            scheduleDelivery()
        }
    }

    static func drainBatch() {
        drainRequests(limit: 2)
    }

    private static func drainRequests(limit: Int) {
        let count = min(requests.count, limit)
        for _ in 0 ..< count {
            guard !requests.isEmpty else { break }
            let index = requests.startIndex
            let request = requests[index]
            requests[index] = nil
            requests.removeFirst()
            request?()
        }
        if requests.isEmpty {
            requests = []
        } else if requests.startIndex >= 64 && requests.startIndex > requests.count {
            requests = Array(requests)[...]
        }
    }

    static func make() -> LoomCaptureMask? {
        guard #available(macOS 10.15, *), let sample = opaqueSample else { return nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = LoomCaptureMask()
        mask.preventsCapture = true
        mask.videoGravity = .resize
        if let timebase = stoppedTimebase { mask.controlTimebase = timebase }
        CATransaction.commit()
        if #available(macOS 14.0, *) {
            mask.sampleBufferRenderer.enqueue(sample)
        } else {
            mask.enqueue(sample)
        }
        return mask
    }

    static func drainForTesting() {
        drainRequests(limit: requests.count)
    }

    static func request(on layer: CALayer) -> Request? {
        unsafe objc_getAssociatedObject(layer, &requestKey) as? Request
    }

    static func setRequest(_ request: Request?, on layer: CALayer) {
        if request == nil, unsafe objc_getAssociatedObject(layer, &requestKey) == nil { return }
        unsafe objc_setAssociatedObject(layer, &requestKey, request, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    override func action(forKey event: String) -> any CAAction? {
        NSNull()
    }

    private static let stoppedTimebase: CMTimebase? = {
        guard let timebase = hostClockTimebase() else { return nil }
        CMTimebaseSetRate(timebase, rate: 0)
        return timebase
    }()

    private static func hostClockTimebase() -> CMTimebase? {
        guard #available(macOS 10.15, *) else { return nil }
        if #available(macOS 12.0, *) {
            return try? CMTimebase(sourceClock: CMClockGetHostTimeClock())
        } else {
            return try? CMTimebase(masterClock: CMClockGetHostTimeClock())
        }
    }

    private static let opaqueSample: CMSampleBuffer? = {
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        var pixelBuffer: CVPixelBuffer?
        guard unsafe CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, attributes, &pixelBuffer) == kCVReturnSuccess, let pixelBuffer else { return nil }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else { return nil }
        if let pixels = unsafe CVPixelBufferGetBaseAddress(pixelBuffer) {
            unsafe memset(pixels, 255, CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        var format: CMVideoFormatDescription?
        guard unsafe CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard unsafe CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary], let attachment = attachments.first {
            attachment[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return sample
    }()
}
