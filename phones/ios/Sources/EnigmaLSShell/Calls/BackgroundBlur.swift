import Foundation
import CoreImage
import CoreVideo
import ImageIO
import QuartzCore
import Vision

/// The background blur of a native call (app-shell-calls.md 9.4): a step between the camera and the
/// call's video source, on the phone, off by default, remembered per phone. Apple's Vision finds the
/// person (`VNGeneratePersonSegmentationRequest`, balanced quality, iOS 15), Core Image blends the
/// frame with a blurred copy through that mask. No library, no download; nothing leaves the phone.
///
/// The mask is made at most 15 times a second and reused between (the camera gives 30). A phone
/// too slow for that (the mask takes longer than a frame of 15 a second, on average) blurs the whole
/// picture instead, as the website does, and says so once (`onWholePicture`).
///
/// The engine calls `process` on its capture queue for each camera frame while the call's `blur` is
/// on, and sends what it returns.
public final class BackgroundBlur {
    public static let shared = BackgroundBlur()

    /// Whether this phone's calls start blurred (the person's last choice), under the configuration's
    /// `blurDefaultsKey`
    public static var remembered: Bool {
        get { EnigmaLS.configuration.map { UserDefaults.standard.bool(forKey: $0.ids.blurDefaultsKey) } ?? false }
        set {
            guard let key = EnigmaLS.configuration?.ids.blurDefaultsKey else { return }
            UserDefaults.standard.set(newValue, forKey: key)
        }
    }

    /// The person's picture blurs as a whole from now on (a slow phone), on the capture queue
    public var onWholePicture: (() -> Void)?

    private let request: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let maskEvery: CFTimeInterval = 1.0 / 15
    private let blurRadius: Double = 18
    private var mask: CIImage?
    private var maskAt: CFTimeInterval = 0
    private var maskCost: CFTimeInterval = 0
    private var masksMade = 0
    private var whole = false
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0

    /// Starts a call's blur afresh (a new call: a phone found slow before is measured again).
    public func reset() {
        mask = nil
        maskAt = 0
        maskCost = 0
        masksMade = 0
        whole = false
    }

    /// The camera's frame with its background blurred (`orientation`: how the frame lies, as the
    /// capturer's rotation says, so that Vision finds a person standing up). The frame itself when it
    /// cannot be done.
    public func process(_ frame: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> CVPixelBuffer {
        let image = CIImage(cvPixelBuffer: frame)
        let blurred = image.clampedToExtent().applyingGaussianBlur(sigma: blurRadius).cropped(to: image.extent)
        let output: CIImage
        if whole {
            output = blurred
        } else {
            let now = CACurrentMediaTime()
            if mask == nil || now - maskAt >= maskEvery {
                if let made = makeMask(frame, orientation: orientation, extent: image.extent) { mask = made }
                maskAt = now
                let cost = CACurrentMediaTime() - now
                masksMade += 1
                // A running average over the last masks: one slow frame does not decide
                maskCost = masksMade == 1 ? cost : maskCost * 0.9 + cost * 0.1
                if masksMade >= 30, maskCost > maskEvery {
                    whole = true
                    onWholePicture?()
                }
            }
            guard let mask else { return frame }
            output = image.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: blurred,
                kCIInputMaskImageKey: mask
            ])
        }
        guard let target = buffer(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame)) else { return frame }
        context.render(output, to: target)
        return target
    }

    /// The person's mask, scaled to the frame and turned back to the frame's own orientation.
    private func makeMask(_ frame: CVPixelBuffer, orientation: CGImagePropertyOrientation, extent: CGRect) -> CIImage? {
        let handler = VNImageRequestHandler(cvPixelBuffer: frame, orientation: orientation, options: [:])
        guard (try? handler.perform([request])) != nil,
              let result = request.results?.first?.pixelBuffer else { return nil }
        // Vision answers in the upright picture's orientation: back to the frame's
        let upright = CIImage(cvPixelBuffer: result).oriented(BackgroundBlur.inverse(of: orientation))
        let size = upright.extent.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scaled = upright
            .transformed(by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: extent.width / size.width, y: extent.height / size.height))
        return scaled
    }

    /// The orientation that undoes another.
    static func inverse(of orientation: CGImagePropertyOrientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .left: return .right
        case .right: return .left
        default: return orientation
        }
    }

    private func buffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool == nil || poolWidth != width || poolHeight != height {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created)
            pool = created
            poolWidth = width
            poolHeight = height
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }
}
