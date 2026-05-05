import AVFoundation
import Combine
import CoreImage
import CoreVideo
import Compression
import UIKit

/// Manages the front TrueDepth camera: RGB video + depth + intrinsics.
/// Publishes synchronized frames via Combine.
final class CameraManager: NSObject, ObservableObject {

    // MARK: - Published state
    @Published var isRunning = false
    @Published var fps: Double = 0.0

    // Frame callback: (rgbJPEG, depthCompressed, depthW, depthH, intrinsics, rgbW, rgbH)
    var onFrame: ((Data, Data, Int, Int, [Float], Int, Int) -> Void)?

    // MARK: - Capture session
    let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let depthOutput = AVCaptureDepthDataOutput()
    private var synchronizer: AVCaptureDataOutputSynchronizer?
    private let queue = DispatchQueue(label: "camera.session", qos: .userInitiated)

    private var frameCount: UInt32 = 0
    private var lastFPSUpdate = CFAbsoluteTimeGetCurrent()
    private var fpsFrameCount = 0

    // JPEG compression
    // MARK: - Setup

    func setup() throws {
        guard let device = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front) else {
            throw CameraError.noTrueDepthCamera
        }

        // Find a format that supports depth at 640x480
        let formats = device.formats.filter { format in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return dims.width == 640 && dims.height == 480
            && format.supportedDepthDataFormats.contains(where: { _ in true })
        }

        guard let targetFormat = formats.first else {
            throw CameraError.noDepthFormat
        }

        try device.lockForConfiguration()

        // Set the depth-capable format
        device.activeFormat = targetFormat

        // Pick a depth format (prefer 16-bit disparity or depth)
        if let depthFormat = targetFormat.supportedDepthDataFormats.first(where: {
            $0.formatDescription.mediaSubType.rawValue == kCVPixelFormatType_DepthFloat16
        }) ?? targetFormat.supportedDepthDataFormats.first {
            device.activeDepthDataFormat = depthFormat
        }

        device.unlockForConfiguration()

        // Add inputs
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        session.sessionPreset = .vga640x480

        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)

        // RGB video output
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(videoOutput) else { throw CameraError.cannotAddOutput }
        session.addOutput(videoOutput)

        // Depth output
        guard session.canAddOutput(depthOutput) else { throw CameraError.cannotAddOutput }
        session.addOutput(depthOutput)
        if let connection = depthOutput.connection(with: .depthData) {
            connection.isEnabled = true
        }

        // Synchronizer for RGB + depth pairing
        synchronizer = AVCaptureDataOutputSynchronizer(dataOutputs: [videoOutput, depthOutput])
        synchronizer?.setDelegate(self, queue: queue)

        session.commitConfiguration()
    }

    func start() {
        queue.async { [weak self] in
            self?.session.startRunning()
            DispatchQueue.main.async { self?.isRunning = true }
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.session.stopRunning()
            DispatchQueue.main.async { self?.isRunning = false }
        }
    }

    // MARK: - Helpers

    private func extractIntrinsics(from depthData: AVDepthData) -> [Float] {
        let calibration = depthData.cameraCalibrationData
        let matrix = calibration?.intrinsicMatrix
            ?? matrix_float3x3(
                simd_float3(600, 0, 0),
                simd_float3(0, 600, 0),
                simd_float3(320, 240, 0)
            )
        // intrinsicMatrix is [fx 0 0; s fy 0; cx cy 1] — we need fx, fy, cx, cy
        return [
            matrix.columns.0.x, // fx
            matrix.columns.1.y, // fy
            matrix.columns.2.x, // cx
            matrix.columns.2.y, // cy
        ]
    }

    private func compressJPEG(pixelBuffer: CVPixelBuffer) -> Data? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        return UIImage(ciImage: ciImage).jpegData(compressionQuality: 0.6)
    }

    private func compressDepth(depthMap: CVPixelBuffer) -> Data? {
        // depthMap is float16 (kCVPixelFormatType_DepthFloat16)
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }

        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        let rowBytes = CVPixelBufferGetBytesPerRow(depthMap)
        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return nil }

        let pixelBytes = 2  // float16
        var raw = Data(capacity: width * height * pixelBytes)
        for row in 0..<height {
            let src = base.advanced(by: row * rowBytes)
            raw.append(src.assumingMemoryBound(to: UInt8.self), count: width * pixelBytes)
        }
        return raw  // Uncompressed for now
    }
}

// MARK: - Compression helper

private func compression_encode(
    _ src: UnsafePointer<UInt8>, _ srcSize: Int, _ algorithm: compression_algorithm
) -> Data? {
    let dstSize = srcSize + srcSize / 2 + 16
    var result = Data(count: dstSize)
    let actualSize = result.withUnsafeMutableBytes { dst in
        compression_encode_buffer(
            dst.baseAddress!.assumingMemoryBound(to: UInt8.self),
            dst.count,
            src,
            srcSize,
            nil,
            algorithm
        )
    }
    guard actualSize > 0 else { return nil }
    result.count = actualSize
    return result
}

// MARK: - AVCaptureDataOutputSynchronizerDelegate

extension CameraManager: AVCaptureDataOutputSynchronizerDelegate {
    func dataOutputSynchronizer(
        _ synchronizer: AVCaptureDataOutputSynchronizer,
        didOutput synchronizedDataCollection: AVCaptureSynchronizedDataCollection
    ) {
        guard let videoSync = synchronizedDataCollection.synchronizedData(for: videoOutput)
                as? AVCaptureSynchronizedSampleBufferData,
              let depthSync = synchronizedDataCollection.synchronizedData(for: depthOutput)
                as? AVCaptureSynchronizedDepthData
        else { return }

        let videoBuffer = videoSync.sampleBuffer
        let depthData = depthSync.depthData

        guard let rgbPixelBuffer = CMSampleBufferGetImageBuffer(videoBuffer),
              let jpeg = compressJPEG(pixelBuffer: rgbPixelBuffer) else { return }

        // Convert disparity to real depth (meters) if needed
        let depthDataMeters: AVDepthData
        if depthData.depthDataType != kCVPixelFormatType_DepthFloat16 {
            depthDataMeters = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat16)
        } else {
            depthDataMeters = depthData
        }
        let depthMap = depthDataMeters.depthDataMap
        guard let depthCompressed = compressDepth(depthMap: depthMap) else { return }

        let depthW = CVPixelBufferGetWidth(depthMap)
        let depthH = CVPixelBufferGetHeight(depthMap)
        let rgbW = CVPixelBufferGetWidth(rgbPixelBuffer)
        let rgbH = CVPixelBufferGetHeight(rgbPixelBuffer)
        let intrinsics = extractIntrinsics(from: depthData)

        // FPS tracking
        frameCount += 1
        fpsFrameCount += 1
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastFPSUpdate >= 1.0 {
            let current = Double(fpsFrameCount) / (now - lastFPSUpdate)
            DispatchQueue.main.async { self.fps = current }
            fpsFrameCount = 0
            lastFPSUpdate = now
        }

        onFrame?(jpeg, depthCompressed, depthW, depthH, intrinsics, rgbW, rgbH)
    }
}

// MARK: - Errors

enum CameraError: Error {
    case noTrueDepthCamera
    case noDepthFormat
    case cannotAddInput
    case cannotAddOutput
}
