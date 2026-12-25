import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import os
import QuartzCore
import Vision

// MARK: - Camera Status, Discovery & Telemetry

public enum SpatialCameraStatus: Equatable, Sendable {
    case idle
    case warming
    case active(cameraName: String)
    case permissionDenied
    case permissionNotDetermined
    case cameraBusy
    case noCamera
    case lowLight
    case stalledNoFrames

    public var isUsable: Bool {
        switch self {
        case .warming, .active, .lowLight: true
        case .idle, .permissionDenied, .permissionNotDetermined, .cameraBusy, .noCamera, .stalledNoFrames: false
        }
    }

    public var fallbackHintPTBR: String? {
        switch self {
        case .permissionDenied:
            L("Câmera bloqueada nos Ajustes · usando teclado e mouse")
        case .permissionNotDetermined:
            L("Libere a câmera para olhar ou usar gestos")
        case .cameraBusy:
            L("Câmera ocupada em outro app · usando teclado e mouse")
        case .noCamera:
            L("Nenhuma câmera disponível · usando teclado e mouse")
        case .lowLight:
            L("Pouca luz para rastrear bem · use mouse ou teclado")
        case .stalledNoFrames:
            L("Câmera sem sinal · reinicie o MiniBox ou verifique Câmera nos Ajustes")
        case .idle, .warming, .active:
            nil
        }
    }
}

public struct SpatialCameraDeviceDescriptor: Equatable, Sendable {
    public let uniqueID: String
    public let localizedName: String
    public let isBuiltIn: Bool
    public let isContinuity: Bool
    public let isInUseByAnotherApp: Bool

    public init(
        uniqueID: String,
        localizedName: String,
        isBuiltIn: Bool,
        isContinuity: Bool,
        isInUseByAnotherApp: Bool = false
    ) {
        self.uniqueID = uniqueID
        self.localizedName = localizedName
        self.isBuiltIn = isBuiltIn
        self.isContinuity = isContinuity
        self.isInUseByAnotherApp = isInUseByAnotherApp
    }
}

public struct SpatialPipelineTelemetry: Codable, Equatable, Sendable {
    public let cameraName: String
    public let cameraStatusRaw: String
    public let coldStartToFirstFrameMs: Double?
    public let frameCount: Int
    public let droppedFrames: Int
    public let fps: Double
    public let inferenceP50Ms: Double
    public let inferenceP95Ms: Double
    public let teardownDurationMs: Double?

    public init(
        cameraName: String,
        cameraStatusRaw: String,
        coldStartToFirstFrameMs: Double?,
        frameCount: Int,
        droppedFrames: Int,
        fps: Double,
        inferenceP50Ms: Double,
        inferenceP95Ms: Double,
        teardownDurationMs: Double?
    ) {
        self.cameraName = cameraName
        self.cameraStatusRaw = cameraStatusRaw
        self.coldStartToFirstFrameMs = coldStartToFirstFrameMs
        self.frameCount = frameCount
        self.droppedFrames = droppedFrames
        self.fps = fps
        self.inferenceP50Ms = inferenceP50Ms
        self.inferenceP95Ms = inferenceP95Ms
        self.teardownDurationMs = teardownDurationMs
    }
}

public struct SpatialCameraFrameSnapshot: Equatable, Sendable {
    public let sample: SpatialTrackingSample?
    public let status: SpatialCameraStatus
    public let telemetry: SpatialPipelineTelemetry
}

// MARK: - Live Privacy-First AVFoundation + Vision Pipeline

/// Captures 640×480 `420v` frames off the main thread ONLY while the Spatial HUD is open,
/// executes reused Apple Vision hand-pose + face-landmarks requests within tight latency budgets,
/// and tears down hardware immediately on close so the camera LED turns off in ≤ 250ms.
public final class MiniBoxSpatialCameraPipeline: @unchecked Sendable {
    private struct SharedState: Sendable {
        var latestSample: SpatialTrackingSample?
        var status: SpatialCameraStatus = .idle
        var cameraName: String = ""
        var startGeneration: UInt64 = 0
        var handOnly: Bool = false
        var startInstant: UInt64 = 0
        var firstFrameInstant: UInt64?
        var frameCount: Int = 0
        var nextSequenceNumber: UInt64 = 0
        var droppedFrames: Int = 0
        var inferenceDurationsMs: [Double] = []
        var lastTeardownDurationMs: Double?
        var trace = SpatialTraceBuffer(capacity: 600)
    }

    private final class CaptureRelay: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
        weak var owner: MiniBoxSpatialCameraPipeline?

        func captureOutput(
            _ output: AVCaptureOutput,
            didOutput sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            owner?.processSampleBuffer(sampleBuffer)
        }

        func captureOutput(
            _ output: AVCaptureOutput,
            didDrop sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            owner?.recordDroppedFrame()
        }
    }

    private let sessionQueue = DispatchQueue(label: "com.minibox.spatial.session", qos: .userInitiated)
    private let visionQueue = DispatchQueue(label: "com.minibox.spatial.vision", qos: .userInteractive)
    private let shared = OSAllocatedUnfairLock(initialState: SharedState())
    private let relay = CaptureRelay()

    // Owned exclusively by sessionQueue
    private var captureSession: AVCaptureSession?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var sessionToken: UInt64 = 0

    // Owned exclusively by visionQueue
    private let sequenceHandler = VNSequenceRequestHandler()
    private var visionFrameIndex: UInt64 = 0
    private var handRecentlySeenFrames: Int = 0
    private var lastSeenGeneration: UInt64 = 0
    private let faceRectRequest: VNDetectFaceRectanglesRequest = {
        let req = VNDetectFaceRectanglesRequest()
        req.revision = VNDetectFaceRectanglesRequestRevision3
        return req
    }()
    private let handRequest: VNDetectHumanHandPoseRequest = {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 1
        return req
    }()
    private let faceRequest: VNDetectFaceLandmarksRequest = {
        let req = VNDetectFaceLandmarksRequest()
        req.revision = VNDetectFaceLandmarksRequestRevision3
        req.constellation = .constellation76Points
        return req
    }()

    private static let didPrewarm = OSAllocatedUnfairLock(initialState: false)
    public static let firstFrameWatchdogSeconds: Double = 3.5

    public static func shouldMarkStalledNoFrames(status: SpatialCameraStatus, frameCount: Int) -> Bool {
        status == .warming && frameCount == 0
    }

    public init() {
        relay.owner = self
    }

    deinit {
        stopSynchronouslyIfNeeded()
    }

    // MARK: - Device Selection (Continuity-Camera Safe)

    public static func selectBestCameraDescriptor(
        _ candidates: [SpatialCameraDeviceDescriptor],
        preferBuiltIn: Bool
    ) -> SpatialCameraDeviceDescriptor? {
        let usable = candidates.filter { descriptor in
            if descriptor.isContinuity { return false }
            let lower = descriptor.localizedName.lowercased()
            if preferBuiltIn && (lower.contains("iphone") || lower.contains("ipad")) {
                return false
            }
            return true
        }
        if let builtIn = usable.first(where: { $0.isBuiltIn && !$0.isInUseByAnotherApp }) {
            return builtIn
        }
        if let freeExternal = usable.first(where: { !$0.isInUseByAnotherApp }) {
            return freeExternal
        }
        if preferBuiltIn {
            return usable.first(where: \.isBuiltIn) ?? usable.first
        }
        return candidates.first(where: { !$0.isInUseByAnotherApp }) ?? candidates.first
    }

    private static func discoverAVCamera(preferBuiltIn: Bool) -> (device: AVCaptureDevice?, busyFallback: Bool) {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        let mapped = session.devices.map { dev in
            let isCont = dev.deviceType == .continuityCamera
                || dev.localizedName.localizedCaseInsensitiveContains("iPhone")
                || dev.localizedName.localizedCaseInsensitiveContains("iPad")
            return SpatialCameraDeviceDescriptor(
                uniqueID: dev.uniqueID,
                localizedName: dev.localizedName,
                isBuiltIn: dev.deviceType == .builtInWideAngleCamera,
                isContinuity: isCont,
                isInUseByAnotherApp: dev.isInUseByAnotherApplication
            )
        }
        guard let picked = selectBestCameraDescriptor(mapped, preferBuiltIn: preferBuiltIn) else {
            return (nil, false)
        }
        let dev = session.devices.first(where: { $0.uniqueID == picked.uniqueID })
        return (dev, picked.isInUseByAnotherApp)
    }

    // MARK: - Lifecycle

    public func start(preferBuiltInCamera: Bool = true, requestPermissionIfNeeded: Bool = true, handOnly: Bool = false) {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let generation = shared.withLock { state -> UInt64 in
            state.startGeneration &+= 1
            state.handOnly = handOnly
            state.latestSample = nil
            state.firstFrameInstant = nil
            state.startInstant = nowNs
            state.frameCount = 0
            state.droppedFrames = 0
            state.inferenceDurationsMs.removeAll(keepingCapacity: true)
            state.trace.clear()
            state.status = .warming
            return state.startGeneration
        }

        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        switch auth {
        case .denied, .restricted:
            shared.withLock {
                if $0.startGeneration == generation { $0.status = .permissionDenied }
            }
            return
        case .notDetermined:
            guard requestPermissionIfNeeded else {
                shared.withLock {
                    if $0.startGeneration == generation { $0.status = .permissionNotDetermined }
                }
                return
            }
            shared.withLock {
                if $0.startGeneration == generation { $0.status = .permissionNotDetermined }
            }
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                let stillWaiting = self.shared.withLock {
                    $0.startGeneration == generation && $0.status == .permissionNotDetermined
                }
                guard stillWaiting else { return }
                if granted {
                    self.start(preferBuiltInCamera: preferBuiltInCamera, requestPermissionIfNeeded: false, handOnly: handOnly)
                } else {
                    self.shared.withLock {
                        if $0.startGeneration == generation { $0.status = .permissionDenied }
                    }
                }
            }
            return
        case .authorized:
            break
        @unknown default:
            shared.withLock { $0.status = .permissionDenied }
            return
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            let stillActive = self.shared.withLock { $0.startGeneration == generation }
            guard stillActive else { return }
            self.sessionToken &+= 1
            let token = self.sessionToken
            self.startSessionOnQueue(preferBuiltIn: preferBuiltInCamera, expectedToken: token, generation: generation, handOnly: handOnly)
        }
    }

    public func stop(completion: (@Sendable (Double) -> Void)? = nil) {
        shared.withLock { state in
            state.startGeneration &+= 1
            state.status = .idle
        }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.sessionToken &+= 1
            let ms = self.teardownSessionOnQueue()
            completion?(ms)
        }
    }

    @discardableResult
    public func stopAndWait(timeoutSeconds: Double = 0.5) -> Double {
        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var ms: Double = 0 }
        let box = Box()
        stop { elapsed in
            box.ms = elapsed
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + timeoutSeconds)
        return box.ms
    }

    private func stopSynchronouslyIfNeeded() {
        let hasSession = shared.withLock { $0.status != .idle }
        guard hasSession else { return }
        sessionQueue.sync {
            self.sessionToken &+= 1
            _ = self.teardownSessionOnQueue()
        }
    }

    public func latestSnapshot() -> SpatialCameraFrameSnapshot {
        shared.withLock { state in
            let telemetry = buildTelemetryLocked(from: state)
            return SpatialCameraFrameSnapshot(
                sample: state.latestSample,
                status: state.status,
                telemetry: telemetry
            )
        }
    }

    public func recordedTraceSamples() -> [SpatialTrackingSample] {
        shared.withLock { $0.trace.samples }
    }

    /// Pre-compiles Vision ANE/CoreML graphs off the main thread using a synthetic blank buffer
    /// (zero camera access, zero LED) so the first spatial summon locks on immediately.
    public static func prewarmVisionRequestsInBackground() {
        let shouldRun = didPrewarm.withLock { ran -> Bool in
            guard !ran else { return false }
            ran = true
            return true
        }
        guard shouldRun else { return }

        DispatchQueue.global(qos: .utility).async {
            var pixelBuffer: CVPixelBuffer?
            let attrs: [CFString: Any] = [
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            ]
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                320,
                240,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                attrs as CFDictionary,
                &pixelBuffer
            )
            guard let pb = pixelBuffer else { return }
            let seq = VNSequenceRequestHandler()
            let rect = VNDetectFaceRectanglesRequest()
            rect.revision = VNDetectFaceRectanglesRequestRevision3
            let hand = VNDetectHumanHandPoseRequest()
            hand.maximumHandCount = 1
            let landmarks = VNDetectFaceLandmarksRequest()
            landmarks.revision = VNDetectFaceLandmarksRequestRevision3
            landmarks.constellation = .constellation76Points
            landmarks.inputFaceObservations = [
                VNFaceObservation(boundingBox: CGRect(x: 0.3, y: 0.3, width: 0.35, height: 0.4))
            ]
            try? seq.perform([rect, hand], on: pb, orientation: .up)
            try? seq.perform([landmarks], on: pb, orientation: .up)
        }
    }

    /// Executes the reused Vision hand+face requests across real 640×480 `420v` pixel buffers
    /// on this Mac's compute backend so inference timing is directly measurable even before
    /// camera TCC is unlocked for CLI binaries.
    public static func benchmarkVisionInference640x480(iterations: Int = 24) -> (p50Ms: Double, p95Ms: Double, warmupMs: Double) {
        benchmarkVisionInference(width: 640, height: 480, iterations: iterations)
    }

    /// Executes the 2-step Rev3 face-rect + Rev3 76-point landmarks + hand-pose requests at 1280×720 (`420v`).
    public static func benchmarkVisionInference720p(iterations: Int = 24) -> (p50Ms: Double, p95Ms: Double, warmupMs: Double) {
        benchmarkVisionInference(width: 1280, height: 720, iterations: iterations)
    }

    private static func benchmarkVisionInference(width: Int, height: Int, iterations: Int) -> (p50Ms: Double, p95Ms: Double, warmupMs: Double) {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard let pb = pixelBuffer else { return (0, 0, 0) }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            memset(base, 128, bytesPerRow * height)
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        let seq = VNSequenceRequestHandler()
        let rect = VNDetectFaceRectanglesRequest()
        rect.revision = VNDetectFaceRectanglesRequestRevision3
        let hand = VNDetectHumanHandPoseRequest()
        hand.maximumHandCount = 1
        let face = VNDetectFaceLandmarksRequest()
        face.revision = VNDetectFaceLandmarksRequestRevision3
        face.constellation = .constellation76Points
        let syntheticFace = VNFaceObservation(boundingBox: CGRect(x: 0.35, y: 0.25, width: 0.3, height: 0.42))

        let w0 = DispatchTime.now().uptimeNanoseconds
        try? seq.perform([rect, hand], on: pb, orientation: .up)
        face.inputFaceObservations = [syntheticFace]
        try? seq.perform([face], on: pb, orientation: .up)
        face.inputFaceObservations = nil
        let warmupMs = Double(DispatchTime.now().uptimeNanoseconds - w0) / 1_000_000.0

        var samples: [Double] = []
        samples.reserveCapacity(iterations)
        for _ in 0..<max(1, iterations) {
            let t0 = DispatchTime.now().uptimeNanoseconds
            try? seq.perform([rect, hand], on: pb, orientation: .up)
            face.inputFaceObservations = [syntheticFace]
            try? seq.perform([face], on: pb, orientation: .up)
            face.inputFaceObservations = nil
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0)
        }
        let sorted = samples.sorted()
        let p50 = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        return (p50, p95, warmupMs)
    }

    // MARK: - AVFoundation Setup & Teardown (sessionQueue)

    private func startSessionOnQueue(preferBuiltIn: Bool, expectedToken: UInt64, generation: UInt64, handOnly: Bool) {
        guard sessionToken == expectedToken else { return }
        _ = teardownSessionOnQueue()

        let discovery = Self.discoverAVCamera(preferBuiltIn: preferBuiltIn)
        guard let device = discovery.device else {
            shared.withLock { $0.status = .noCamera }
            return
        }
        let deviceName = device.localizedName
        if discovery.busyFallback {
            shared.withLock {
                $0.cameraName = deviceName
                $0.status = .cameraBusy
            }
            return
        }

        let session = AVCaptureSession()
        session.beginConfiguration()
        // 16:9 720p preserves full horizontal desk/arm FOV (~33% wider than 4:3 VGA) and sharp fingertip
        // landmarks while keeping Vision hand inference around ~4.4ms p50 on Apple Silicon.
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                shared.withLock { $0.status = .cameraBusy }
                return
            }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            shared.withLock { $0.status = .cameraBusy }
            return
        }

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(relay, queue: visionQueue)

        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            shared.withLock { $0.status = .cameraBusy }
            return
        }
        session.addOutput(output)
        session.commitConfiguration()
        Self.keepFrameRate(of: device)

        captureSession = session
        videoOutput = output

        shared.withLock { state in
            state.cameraName = deviceName
            if state.startGeneration == generation {
                state.status = .warming
            }
        }

        session.startRunning()
        if !session.isRunning {
            _ = teardownSessionOnQueue(finalStatus: .cameraBusy)
            return
        }

        let delayMs = Int((Self.firstFrameWatchdogSeconds * 1000.0).rounded())
        sessionQueue.asyncAfter(deadline: .now() + .milliseconds(delayMs)) { [weak self] in
            guard let self, self.sessionToken == expectedToken else { return }
            let stalled = self.shared.withLock { state in
                state.startGeneration == generation
                    && Self.shouldMarkStalledNoFrames(status: state.status, frameCount: state.frameCount)
            }
            guard stalled else { return }
            _ = self.teardownSessionOnQueue(finalStatus: .stalledNoFrames)
        }
    }

    /// In a dark room the camera goes down to 15 pictures per second, and the hand feels heavy. It stays at 30 here.
    private static func keepFrameRate(of device: AVCaptureDevice) {
        // A value outside the list of the camera is an exception, so the camera's own value is used when it is the 30 one.
        guard let range = device.activeFormat.videoSupportedFrameRateRanges.first(where: { $0.maxFrameRate >= 29.9 && $0.minFrameRate <= 30 }),
              (try? device.lockForConfiguration()) != nil else { return }
        let wanted = range.maxFrameRate < 30.5 ? range.minFrameDuration : CMTime(value: 1, timescale: 30)
        device.activeVideoMinFrameDuration = wanted
        device.activeVideoMaxFrameDuration = wanted
        device.unlockForConfiguration()
    }

    private func teardownSessionOnQueue(finalStatus: SpatialCameraStatus = .idle) -> Double {
        let t0 = DispatchTime.now().uptimeNanoseconds
        videoOutput?.setSampleBufferDelegate(nil, queue: nil)
        if let session = captureSession {
            if session.isRunning {
                session.stopRunning()
            }
            for input in session.inputs { session.removeInput(input) }
            for output in session.outputs { session.removeOutput(output) }
        }
        captureSession = nil
        videoOutput = nil
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
        shared.withLock { state in
            state.status = finalStatus
            state.lastTeardownDurationMs = elapsedMs
        }
        return elapsedMs
    }

    // MARK: - Frame Processing (visionQueue)

    private func recordDroppedFrame() {
        shared.withLock { state in
            state.droppedFrames += 1
        }
    }

    private func processSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        let (active, generation, handOnly) = shared.withLock { ($0.status.isUsable, $0.startGeneration, $0.handOnly) }
        guard active, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        if lastSeenGeneration != generation {
            lastSeenGeneration = generation
            visionFrameIndex = 0
            handRecentlySeenFrames = 0
        }
        visionFrameIndex &+= 1
        let shouldRunHand = handOnly || handRecentlySeenFrames > 0 || (visionFrameIndex % 2 == 1)

        let nowNs = DispatchTime.now().uptimeNanoseconds
        let timestampSeconds = CACurrentMediaTime()
        // The camera stamps the picture on the host clock. A value that does not fit that clock is not used.
        let pictureTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let capturedAt: Double? = (0...1).contains(timestampSeconds - pictureTime) ? pictureTime : nil
        let aspect = Double(CVPixelBufferGetWidth(pixelBuffer)) / Double(max(1, CVPixelBufferGetHeight(pixelBuffer)))

        let brightness = Self.estimateYPlaneBrightness(pixelBuffer)

        let inferStart = DispatchTime.now().uptimeNanoseconds
        var handSample: SpatialHandSample?
        var faceSample: SpatialFaceSample?

        do {
            if handOnly {
                try sequenceHandler.perform([handRequest], on: pixelBuffer, orientation: .up)
                if let handObs = handRequest.results?.first {
                    handSample = Self.extractHandSample(from: handObs, aspect: aspect)
                }
                handRecentlySeenFrames = handSample != nil ? 18 : 0
            } else {
                let step1Requests: [VNRequest] = shouldRunHand ? [faceRectRequest, handRequest] : [faceRectRequest]
                try sequenceHandler.perform(step1Requests, on: pixelBuffer, orientation: .up)
                if shouldRunHand, let handObs = handRequest.results?.first {
                    handSample = Self.extractHandSample(from: handObs, aspect: aspect)
                }
                if shouldRunHand {
                    handRecentlySeenFrames = handSample != nil ? 18 : max(0, handRecentlySeenFrames - 1)
                }
                if let primaryRect = Self.selectPrimaryFace(from: faceRectRequest.results) {
                    faceRequest.inputFaceObservations = [primaryRect]
                    defer { faceRequest.inputFaceObservations = nil }
                    try sequenceHandler.perform([faceRequest], on: pixelBuffer, orientation: .up)
                    let imageSize = CGSize(
                        width: CVPixelBufferGetWidth(pixelBuffer),
                        height: CVPixelBufferGetHeight(pixelBuffer)
                    )
                    faceSample = Self.extractFaceSample(
                        rectObservation: primaryRect,
                        landmarksObservation: faceRequest.results?.first,
                        imageSize: imageSize
                    )
                }
            }
        } catch {
            // Transient frame errors never tear down the HUD.
        }

        let inferMs = Double(DispatchTime.now().uptimeNanoseconds - inferStart) / 1_000_000.0
        let resolvedHand = handSample
        let resolvedFace = faceSample
        let hasDetection = (resolvedHand != nil || resolvedFace != nil)

        shared.withLock { state in
            guard state.status.isUsable else { return }
            if state.firstFrameInstant == nil {
                state.firstFrameInstant = nowNs
            }
            state.frameCount += 1
            state.nextSequenceNumber &+= 1
            let sample = SpatialTrackingSample(
                timestamp: timestampSeconds,
                hand: resolvedHand,
                face: resolvedFace,
                brightness: brightness,
                sequenceNumber: state.nextSequenceNumber,
                capturedAt: capturedAt
            )
            state.latestSample = sample
            state.trace.append(sample)
            state.inferenceDurationsMs.append(inferMs)
            if state.inferenceDurationsMs.count > 240 {
                state.inferenceDurationsMs.removeFirst(state.inferenceDurationsMs.count - 240)
            }
            if !hasDetection && brightness < 0.08 && state.frameCount > 10 {
                state.status = .lowLight
            } else if !state.cameraName.isEmpty {
                state.status = .active(cameraName: state.cameraName)
            }
        }
    }

    // MARK: - Vision Landmark Extraction

    private static func selectPrimaryFace(from faces: [VNFaceObservation]?) -> VNFaceObservation? {
        faces?.max { lhs, rhs in
            (lhs.boundingBox.width * lhs.boundingBox.height) < (rhs.boundingBox.width * rhs.boundingBox.height)
        }
    }

    static func extractHandSample(from observation: VNHumanHandPoseObservation, aspect: Double) -> SpatialHandSample? {
        guard let points = try? observation.recognizedPoints(.all) else {
            return nil
        }

        // Front webcam image mirrors horizontally in self-view: user moving right goes toward x=0 in sensor space.
        func mirror(_ p: VNRecognizedPoint) -> CGPoint {
            CGPoint(x: 1.0 - p.location.x, y: p.location.y)
        }

        let structuralKeys: [VNHumanHandPoseObservation.JointName] = [
            .wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP, .thumbCMC, .indexPIP, .middlePIP, .ringPIP
        ]
        let coreStructuralSet: Set<VNHumanHandPoseObservation.JointName> = [
            .wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP, .indexPIP, .middlePIP
        ]

        var structural: [VNHumanHandPoseObservation.JointName: (point: CGPoint, confidence: Float)] = [:]
        var confidentCount = 0
        var coreCount = 0
        var confSum: Float = 0

        for key in structuralKeys {
            guard let pt = points[key], pt.confidence >= 0.22 else { continue }
            structural[key] = (mirror(pt), pt.confidence)
            if pt.confidence >= 0.25 {
                confidentCount += 1
                confSum += pt.confidence
                if coreStructuralSet.contains(key) {
                    coreCount += 1
                }
            }
        }

        // Tolerate cropped wrists and tilted desk hands while rejecting stray 1-2 joint background noise.
        guard confidentCount >= 3, coreCount >= 2 else { return nil }
        let meanStructuralConfidence = confSum / Float(confidentCount)
        guard meanStructuralConfidence >= 0.32 else { return nil }

        func weightedCentroid(_ keys: [VNHumanHandPoseObservation.JointName]) -> CGPoint? {
            var wx = 0.0
            var wy = 0.0
            var totalW = 0.0
            for key in keys {
                guard let entry = structural[key] else { continue }
                let w = Double(entry.confidence)
                wx += Double(entry.point.x) * w
                wy += Double(entry.point.y) * w
                totalW += w
            }
            guard totalW > 0 else { return nil }
            return CGPoint(x: wx / totalW, y: wy / totalW)
        }

        let mcpKeys: [VNHumanHandPoseObservation.JointName] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
        let fallbackKeys: [VNHumanHandPoseObservation.JointName] = [.indexPIP, .middlePIP, .ringPIP, .thumbCMC]
        guard let knuckleCenter = weightedCentroid(mcpKeys)
            ?? weightedCentroid(fallbackKeys)
            ?? weightedCentroid(structuralKeys) else {
            return nil
        }

        let wristEntry = structural[.wrist]
        let wristPt = wristEntry?.point

        var rawSpan = 0.0
        if let wristPt {
            for key in mcpKeys {
                if let pt = structural[key]?.point {
                    rawSpan = max(rawSpan, hypot(Double(pt.x - wristPt.x), Double(pt.y - wristPt.y)))
                }
            }
        }
        if let indexMCP = structural[.indexMCP]?.point, let littleMCP = structural[.littleMCP]?.point {
            rawSpan = max(rawSpan, hypot(Double(indexMCP.x - littleMCP.x), Double(indexMCP.y - littleMCP.y)) * 1.15)
        }
        if let indexMCP = structural[.indexMCP]?.point, let ringMCP = structural[.ringMCP]?.point {
            rawSpan = max(rawSpan, hypot(Double(indexMCP.x - ringMCP.x), Double(indexMCP.y - ringMCP.y)) * 1.50)
        }
        if let midMCP = structural[.middleMCP]?.point, let midPIP = structural[.middlePIP]?.point {
            rawSpan = max(rawSpan, hypot(Double(midMCP.x - midPIP.x), Double(midMCP.y - midPIP.y)) * 2.10)
        }
        if let idxMCP = structural[.indexMCP]?.point, let idxPIP = structural[.indexPIP]?.point {
            rawSpan = max(rawSpan, hypot(Double(idxMCP.x - idxPIP.x), Double(idxMCP.y - idxPIP.y)) * 2.10)
        }
        if let thumbCMC = structural[.thumbCMC]?.point, let idxMCP = structural[.indexMCP]?.point {
            rawSpan = max(rawSpan, hypot(Double(thumbCMC.x - idxMCP.x), Double(thumbCMC.y - idxMCP.y)) * 1.35)
        }
        if rawSpan == 0 {
            let pts = structural.values.map(\.point)
            for i in pts.indices {
                for j in pts.indices where j > i {
                    rawSpan = max(rawSpan, hypot(Double(pts[i].x - pts[j].x), Double(pts[i].y - pts[j].y)))
                }
            }
        }
        guard rawSpan >= 0.025 else { return nil }

        let palmScale = min(0.38, max(0.04, rawSpan))
        let refKnuckle = structural[.middleMCP]?.point ?? knuckleCenter
        let palmCenter: CGPoint
        let swipeAnchor: CGPoint
        if let wristPt {
            palmCenter = CGPoint(x: (wristPt.x + refKnuckle.x) * 0.5, y: (wristPt.y + refKnuckle.y) * 0.5)
            swipeAnchor = CGPoint(x: knuckleCenter.x * 0.82 + wristPt.x * 0.18, y: knuckleCenter.y * 0.82 + wristPt.y * 0.18)
        } else {
            palmCenter = knuckleCenter
            swipeAnchor = knuckleCenter
        }

        let spread: Double
        if let indexMCP = structural[.indexMCP]?.point, let littleMCP = structural[.littleMCP]?.point {
            spread = hypot(Double(indexMCP.x - littleMCP.x), Double(indexMCP.y - littleMCP.y))
        } else if let indexMCP = structural[.indexMCP]?.point, let ringMCP = structural[.ringMCP]?.point {
            spread = hypot(Double(indexMCP.x - ringMCP.x), Double(indexMCP.y - ringMCP.y)) * 1.35
        } else {
            spread = palmScale * 0.45
        }
        let palmFrontality = max(0.0, min(1.0, ((spread / palmScale) - 0.16) / 0.42))

        let rawIdx = points[.indexTip]
        let rawThm = points[.thumbTip]
        let hasPinchTips = (rawIdx?.confidence ?? 0) >= 0.50 && (rawThm?.confidence ?? 0) >= 0.50

        let meanConfidence: Float
        let idxPt: CGPoint
        let thmPt: CGPoint
        if hasPinchTips, let rawIdx, let rawThm {
            idxPt = mirror(rawIdx)
            thmPt = mirror(rawThm)
            meanConfidence = (confSum + rawIdx.confidence + rawThm.confidence) / Float(confidentCount + 2)
        } else {
            // Keep tracking lateral hand movement cleanly even when tips blur or foreshorten, without faking pinches.
            idxPt = CGPoint(x: knuckleCenter.x, y: knuckleCenter.y + 0.90 * palmScale)
            thmPt = knuckleCenter
            meanConfidence = meanStructuralConfidence
        }
        guard meanConfidence >= 0.32 else { return nil }

        let upsideDownHanging = (wristEntry?.confidence ?? 0) >= 0.45
            && (wristPt.map { Double(knuckleCenter.y) < Double($0.y) - 0.28 } ?? false)
        let isUpright = !upsideDownHanging && knuckleCenter.y >= 0.02

        func fingerInput(
            tip: VNHumanHandPoseObservation.JointName,
            pip: VNHumanHandPoseObservation.JointName,
            mcp: VNHumanHandPoseObservation.JointName,
            tipConfidence: Float = 0.40
        ) -> FingerJointInput {
            FingerJointInput(
                tip: points[tip].flatMap { $0.confidence >= tipConfidence ? mirror($0) : nil },
                pip: points[pip].flatMap { $0.confidence >= 0.35 ? mirror($0) : nil },
                mcp: points[mcp].flatMap { $0.confidence >= 0.28 ? mirror($0) : nil }
            )
        }

        let indexFinger = fingerInput(tip: .indexTip, pip: .indexPIP, mcp: .indexMCP)
        let middleFinger = fingerInput(tip: .middleTip, pip: .middlePIP, mcp: .middleMCP)
        let gestures = classifyHandGestures(
            index: indexFinger,
            middle: middleFinger,
            ring: fingerInput(tip: .ringTip, pip: .ringPIP, mcp: .ringMCP),
            little: fingerInput(tip: .littleTip, pip: .littlePIP, mcp: .littleMCP),
            wrist: wristPt,
            palmScale: palmScale,
            palmFrontality: palmFrontality,
            isUpright: isUpright
        )

        return SpatialHandSample(
            palmCenter: palmCenter,
            swipeAnchor: swipeAnchor,
            indexTip: idxPt,
            thumbTip: thmPt,
            palmScale: palmScale,
            confidence: meanConfidence,
            isUprightActivePose: isUpright,
            isOpenPalm: gestures.isOpenPalm,
            hasPinchTips: hasPinchTips,
            palmFrontality: palmFrontality,
            extendedFingerCount: gestures.extendedFingerCount,
            isClosedFist: gestures.isClosedFist,
            twoFingers: gestures.hasTwoFingersUp
                ? twoFingerPose(index: indexFinger, middle: middleFinger, aspect: aspect, isCertain: gestures.hasOthersClosed)
                : nil,
            raisedFingers: gestures.hasRaisedFinger
                ? raisedFingerPose(
                    index: fingerInput(tip: .indexTip, pip: .indexPIP, mcp: .indexMCP, tipConfidence: 0.25),
                    middle: fingerInput(tip: .middleTip, pip: .middlePIP, mcp: .middleMCP, tipConfidence: 0.25),
                    aspect: aspect, shortest: palmScale * 0.5
                )
                : nil
        )
    }

    /// Lean, height and length of the two raised fingers. The picture is wider than high, so x is corrected first.
    static func twoFingerPose(
        index: FingerJointInput,
        middle: FingerJointInput,
        aspect: Double,
        isCertain: Bool
    ) -> SpatialTwoFingerPose? {
        guard let iTip = index.tip, let mTip = middle.tip, let iBase = index.mcp, let mBase = middle.mcp else { return nil }
        let dx = Double((iTip.x + mTip.x) - (iBase.x + mBase.x)) * 0.5 * aspect
        let dy = Double((iTip.y + mTip.y) - (iBase.y + mBase.y)) * 0.5
        let reach = hypot(dx, dy)
        guard reach > 0.01 else { return nil }
        return SpatialTwoFingerPose(
            tiltDegrees: atan2(dx, dy) * 180 / .pi,
            height: Double(iBase.y + mBase.y) * 0.5,
            side: Double(iBase.x + mBase.x) * 0.5 * aspect,
            reach: reach,
            isCertain: isCertain,
            indexTilt: tilt(index, aspect: aspect, shortest: 0),
            middleTilt: tilt(middle, aspect: aspect, shortest: 0)
        )
    }

    /// The same reading from the fingers that are clear. It needs both knuckles and one finger that is long enough.
    static func raisedFingerPose(
        index: FingerJointInput,
        middle: FingerJointInput,
        aspect: Double,
        shortest: Double
    ) -> SpatialTwoFingerPose? {
        guard let iBase = index.mcp, let mBase = middle.mcp else { return nil }
        let i = tilt(index, aspect: aspect, shortest: shortest), m = tilt(middle, aspect: aspect, shortest: shortest)
        let seen = [i, m].compactMap { $0 }
        guard !seen.isEmpty else { return nil }
        func length(_ finger: FingerJointInput) -> Double {
            guard let tip = finger.tip, let base = finger.mcp else { return 0 }
            return hypot(Double(tip.x - base.x) * aspect, Double(tip.y - base.y))
        }
        return SpatialTwoFingerPose(
            tiltDegrees: seen.reduce(0, +) / Double(seen.count),
            height: Double(iBase.y + mBase.y) * 0.5,
            side: Double(iBase.x + mBase.x) * 0.5 * aspect,
            reach: max(length(index), length(middle)),
            isCertain: false,
            indexTilt: i,
            middleTilt: m
        )
    }

    private static func tilt(_ finger: FingerJointInput, aspect: Double, shortest: Double) -> Double? {
        guard let tip = finger.tip, let base = finger.mcp else { return nil }
        let dx = Double(tip.x - base.x) * aspect, dy = Double(tip.y - base.y)
        guard hypot(dx, dy) > max(0.01, shortest) else { return nil }
        let degrees = atan2(dx, dy) * 180 / .pi
        // A finger that points sideways or down is not raised.
        return abs(degrees) < 75 ? degrees : nil
    }

    struct FingerJointInput: Sendable {
        let tip: CGPoint?
        let pip: CGPoint?
        let mcp: CGPoint?
    }

    struct HandGestureClassification: Equatable, Sendable {
        let extendedFingerCount: Int
        let curledCount: Int
        let detectedNonThumbCount: Int
        let isOpenPalm: Bool
        let isClosedFist: Bool
        /// Index and middle finger up, and no other finger up.
        let hasTwoFingersUp: Bool
        /// At least one of the other two fingers was seen closed.
        let hasOthersClosed: Bool
        /// Index or middle finger up, and the hand is not open and not a fist.
        let hasRaisedFinger: Bool
    }

    static func classifyHandGestures(
        index: FingerJointInput,
        middle: FingerJointInput,
        ring: FingerJointInput,
        little: FingerJointInput,
        wrist: CGPoint?,
        palmScale: Double,
        palmFrontality: Double,
        isUpright: Bool
    ) -> HandGestureClassification {
        func dist(_ a: CGPoint, _ b: CGPoint) -> Double {
            hypot(Double(a.x - b.x), Double(a.y - b.y))
        }

        struct FingerState {
            let isExtended: Bool
            let isCurled: Bool
            let isDetected: Bool
        }

        func analyze(_ input: FingerJointInput) -> FingerState {
            let isDetected = (input.tip != nil) || (input.pip != nil && input.mcp != nil)
            guard let tipPt = input.tip else {
                return FingerState(isExtended: false, isCurled: false, isDetected: isDetected)
            }

            let tipToMCP = input.mcp.map { dist(tipPt, $0) }
            let tipToWrist = wrist.map { dist(tipPt, $0) }

            let extendedByLength = (tipToMCP.map { $0 > palmScale * 0.56 } ?? false)
                || (tipToWrist.map { $0 > palmScale * 1.38 } ?? false)

            let notCollapsedInward: Bool
            if let pipPt = input.pip {
                let tipToPIP = dist(tipPt, pipPt)
                let pipToMCP = input.mcp.map { dist(pipPt, $0) }
                let pipToWrist = wrist.map { dist(pipPt, $0) }
                let beyondMCP: Bool = {
                    guard let tipToMCP, let pipToMCP else { return true }
                    return tipToMCP > pipToMCP * 1.05
                }()
                let beyondWrist: Bool = {
                    guard let tipToWrist, let pipToWrist else { return true }
                    return tipToWrist > pipToWrist * 1.02
                }()
                notCollapsedInward = tipToPIP >= palmScale * 0.16 && beyondMCP && beyondWrist
            } else {
                notCollapsedInward = true
            }
            let isExtended = extendedByLength && notCollapsedInward

            let curledByMCP = tipToMCP.map { $0 < palmScale * 0.43 } ?? false
            let curledByWrist = tipToWrist.map { $0 < palmScale * 1.18 } ?? false
            let curledPastPIPByWrist: Bool = {
                guard let pipPt = input.pip, let wrist else { return false }
                return dist(tipPt, wrist) <= dist(pipPt, wrist) * 1.05
            }()
            let curledPastPIPByMCP: Bool = {
                guard wrist == nil, let pipPt = input.pip, let mcpPt = input.mcp else { return false }
                return dist(tipPt, mcpPt) <= dist(pipPt, mcpPt) * 1.05
            }()
            let isCurled = !isExtended && (curledByMCP || curledByWrist || curledPastPIPByWrist || curledPastPIPByMCP)

            return FingerState(isExtended: isExtended, isCurled: isCurled, isDetected: isDetected)
        }

        let indexState = analyze(index)
        let middleState = analyze(middle)
        let ringState = analyze(ring)
        let littleState = analyze(little)
        let states = [indexState, middleState, ringState, littleState]

        let extendedCount = states.filter(\.isExtended).count
        let curledCount = states.filter(\.isCurled).count
        let detectedNonThumbCount = states.filter(\.isDetected).count

        let isOpenPalm = isUpright && extendedCount >= 3
        // A pinch with the other fingers closed is not a fist: its index tip stays away from the knuckle.
        let indexIsOut: Bool = {
            guard let tip = index.tip, let base = index.mcp else { return false }
            return dist(tip, base) > palmScale * 0.55
        }()
        let isClosedFist = isUpright
            && palmFrontality >= 0.25
            && extendedCount == 0
            && curledCount >= 3
            && detectedNonThumbCount >= 3
            && !indexIsOut

        let hasTwoFingersUp = isUpright
            && palmFrontality >= 0.20
            && indexState.isExtended
            && middleState.isExtended
            && !ringState.isExtended
            && !littleState.isExtended

        return HandGestureClassification(
            extendedFingerCount: extendedCount,
            curledCount: curledCount,
            detectedNonThumbCount: detectedNonThumbCount,
            isOpenPalm: isOpenPalm,
            isClosedFist: isClosedFist,
            hasTwoFingersUp: hasTwoFingersUp,
            hasOthersClosed: ringState.isCurled || littleState.isCurled,
            hasRaisedFinger: isUpright && !isClosedFist && !(ringState.isExtended && littleState.isExtended)
                && (indexState.isExtended || middleState.isExtended)
        )
    }

    private static func extractFaceSample(
        rectObservation: VNFaceObservation,
        landmarksObservation: VNFaceObservation?,
        imageSize: CGSize
    ) -> SpatialFaceSample? {
        // Vision face yaw: negative when user turns head toward screen right (mirroring camera left); negate to +x right.
        let rawYaw = -(rectObservation.yaw?.doubleValue ?? landmarksObservation?.yaw?.doubleValue ?? 0)
        // Vision face pitch (VNObservation.h): positive corresponds to nodding head DOWN; negate so +pitch tilts UP.
        let visionPitch = (rectObservation.pitch?.doubleValue ?? landmarksObservation?.pitch?.doubleValue).map { -$0 }
        let rawRoll = rectObservation.roll?.doubleValue ?? landmarksObservation?.roll?.doubleValue ?? 0

        var irisSamplesX: [Double] = []
        var irisSamplesY: [Double] = []
        var openRatios: [Double] = []
        var eyeMidpoints: [CGPoint] = []

        if let landmarks = landmarksObservation?.landmarks {
            for (eye, pupil) in [(landmarks.leftEye, landmarks.leftPupil), (landmarks.rightEye, landmarks.rightPupil)] {
                guard let eyeRegion = eye else { continue }
                let eyePts = eyeRegion.pointsInImage(imageSize: imageSize)
                guard eyePts.count >= 4,
                      let leftCorner = eyePts.min(by: { $0.x < $1.x }),
                      let rightCorner = eyePts.max(by: { $0.x < $1.x }) else {
                    continue
                }

                let dx = Double(rightCorner.x - leftCorner.x)
                let dy = Double(rightCorner.y - leftCorner.y)
                let eyeWidth = hypot(dx, dy)
                guard eyeWidth >= 6.0 else { continue }

                // Rigid corner-to-corner axis eliminates eyelid droop and head roll cross-talk.
                let ux = dx / eyeWidth
                let uy = dy / eyeWidth
                let vx = -uy
                let vy = ux

                let midX = Double(leftCorner.x + rightCorner.x) * 0.5
                let midY = Double(leftCorner.y + rightCorner.y) * 0.5
                eyeMidpoints.append(CGPoint(x: midX, y: midY))

                var minV = Double.greatestFiniteMagnitude
                var maxV = -Double.greatestFiniteMagnitude
                for pt in eyePts {
                    let proj = (Double(pt.x) - midX) * vx + (Double(pt.y) - midY) * vy
                    minV = min(minV, proj)
                    maxV = max(maxV, proj)
                }
                openRatios.append(max(0.01, (maxV - minV) / eyeWidth))

                if let pupilPt = pupil?.pointsInImage(imageSize: imageSize).first {
                    let px = Double(pupilPt.x) - midX
                    let py = Double(pupilPt.y) - midY
                    let projX = px * ux + py * uy
                    let projY = px * vx + py * vy
                    guard abs(projX) <= eyeWidth * 0.65 && abs(projY) <= eyeWidth * 0.55 else { continue }

                    let normX = -(projX / (eyeWidth * 0.24))
                    let normY = projY / (eyeWidth * 0.16)
                    irisSamplesX.append(max(-1.5, min(1.5, normX)))
                    irisSamplesY.append(max(-1.5, min(1.5, normY)))
                }
            }
        }

        // Geometric nose/lips pitch backup: resilient even if Vision pitch is absent or noisy.
        var landmarkPitch: Double?
        if let landmarks = landmarksObservation?.landmarks,
           !eyeMidpoints.isEmpty,
           let noseRegion = landmarks.nose,
           let lipsRegion = landmarks.outerLips {
            let nosePts = noseRegion.pointsInImage(imageSize: imageSize)
            let lipsPts = lipsRegion.pointsInImage(imageSize: imageSize)
            if !nosePts.isEmpty && !lipsPts.isEmpty {
                let eyesMidX = eyeMidpoints.map { Double($0.x) }.reduce(0, +) / Double(eyeMidpoints.count)
                let eyesMidY = eyeMidpoints.map { Double($0.y) }.reduce(0, +) / Double(eyeMidpoints.count)
                let noseX = nosePts.map { Double($0.x) }.reduce(0, +) / Double(nosePts.count)
                let noseY = nosePts.map { Double($0.y) }.reduce(0, +) / Double(nosePts.count)
                let mouthX = lipsPts.map { Double($0.x) }.reduce(0, +) / Double(lipsPts.count)
                let mouthY = lipsPts.map { Double($0.y) }.reduce(0, +) / Double(lipsPts.count)

                let faceVX: Double
                let faceVY: Double
                if eyeMidpoints.count >= 2,
                   let left = eyeMidpoints.min(by: { $0.x < $1.x }),
                   let right = eyeMidpoints.max(by: { $0.x < $1.x }) {
                    let fdx = Double(right.x - left.x)
                    let fdy = Double(right.y - left.y)
                    let fLen = max(1.0, hypot(fdx, fdy))
                    faceVX = -fdy / fLen
                    faceVY = fdx / fLen
                } else {
                    faceVX = 0
                    faceVY = 1
                }

                let noseDrop = -((noseX - eyesMidX) * faceVX + (noseY - eyesMidY) * faceVY)
                let mouthDrop = -((mouthX - eyesMidX) * faceVX + (mouthY - eyesMidY) * faceVY)
                if mouthDrop > 10.0 {
                    let rawRatio = noseDrop / mouthDrop
                    landmarkPitch = max(-0.8, min(0.8, (0.52 - rawRatio) * 1.4))
                }
            }
        }

        let rawPitch: Double
        if let vp = visionPitch {
            rawPitch = landmarkPitch.map { vp * 0.82 + $0 * 0.18 } ?? vp
        } else {
            rawPitch = landmarkPitch ?? 0
        }

        let irisX = irisSamplesX.isEmpty ? 0 : irisSamplesX.reduce(0, +) / Double(irisSamplesX.count)
        let irisY = irisSamplesY.isEmpty ? 0 : irisSamplesY.reduce(0, +) / Double(irisSamplesY.count)
        let eyeOpen = openRatios.isEmpty ? 0.32 : openRatios.reduce(0, +) / Double(openRatios.count)

        return SpatialFaceSample(
            yawRadians: rawYaw,
            pitchRadians: rawPitch,
            rollRadians: rawRoll,
            irisOffsetX: irisX,
            irisOffsetY: irisY,
            eyeOpenRatio: eyeOpen,
            confidence: rectObservation.confidence,
            hasPupils: !irisSamplesX.isEmpty,
            hasVisionPitch: visionPitch != nil
        )
    }

    private static func estimateYPlaneBrightness(_ pixelBuffer: CVPixelBuffer) -> Float {
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else {
            return 0.5
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return 0.5 }
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard width > 0, height > 0, stride >= width else { return 0.5 }

        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let rows = 8
        let cols = 8
        var sum = 0
        var count = 0
        for r in 0..<rows {
            let y = (r * height) / rows
            let rowPtr = ptr.advanced(by: y * stride)
            for c in 0..<cols {
                let x = (c * width) / cols
                sum += Int(rowPtr[x])
                count += 1
            }
        }
        guard count > 0 else { return 0.5 }
        return Float(sum) / (Float(count) * 255.0)
    }

    // MARK: - Telemetry Assembly

    private func buildTelemetryLocked(from state: SharedState) -> SpatialPipelineTelemetry {
        let coldStartMs: Double? = state.firstFrameInstant.map {
            Double($0 &- state.startInstant) / 1_000_000.0
        }
        let elapsedSeconds: Double
        if let first = state.firstFrameInstant {
            let now = DispatchTime.now().uptimeNanoseconds
            elapsedSeconds = max(0.05, Double(now &- first) / 1_000_000_000.0)
        } else {
            elapsedSeconds = 0
        }
        let fps = state.frameCount > 1 && elapsedSeconds > 0
            ? Double(state.frameCount - 1) / elapsedSeconds
            : 0

        let sorted = state.inferenceDurationsMs.sorted()
        let p50 = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]

        return SpatialPipelineTelemetry(
            cameraName: state.cameraName,
            cameraStatusRaw: String(describing: state.status),
            coldStartToFirstFrameMs: coldStartMs,
            frameCount: state.frameCount,
            droppedFrames: state.droppedFrames,
            fps: fps,
            inferenceP50Ms: p50,
            inferenceP95Ms: p95,
            teardownDurationMs: state.lastTeardownDurationMs
        )
    }
}
