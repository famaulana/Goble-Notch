import AVFoundation
import Observation
import SwiftUI

/// Camera mirror + mic level. Starts ONLY while the Mirror page is visible, stops on
/// disappear so the green camera light goes off the moment the notch closes.
@Observable
@MainActor
final class MirrorService: NotchFeature {
    private(set) var isRunning = false
    private(set) var cameras: [AVCaptureDevice] = []
    private(set) var selectedCameraID: String?
    private(set) var micLevel: Float = 0          // 0…1, ~15 updates/s
    private(set) var permissionDenied = false
    var mirrored = true

    /// Created on first need (Mirror page shown), not at launch. Same instance afterwards,
    /// so CameraPreview and pageWillAppear always share it whichever touches it first.
    @ObservationIgnored private var _session: AVCaptureSession?
    var session: AVCaptureSession {
        if let s = _session { return s }
        let s = AVCaptureSession()
        _session = s
        return s
    }
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "app.goble.mirror")
    @ObservationIgnored private var audioEngine: AVAudioEngine?
    /// Guards against the page closing before async permission checks finish.
    @ObservationIgnored private var wantRunning = false

    var page: PageID? { .mirror }

    func pageWillAppear() {
        wantRunning = true
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { permissionDenied = true; return }
            permissionDenied = false
            guard wantRunning else { return }
            discoverCameras()
            configure()
            let s = session
            sessionQueue.async { s.startRunning() }
            isRunning = true
            startMic()
        }
    }

    func pageDidDisappear() {
        wantRunning = false
        if let s = _session { sessionQueue.async { s.stopRunning() } }
        isRunning = false
        stopMic()
    }

    func select(cameraID: String) {
        selectedCameraID = cameraID
        configure()
    }

    private func discoverCameras() {
        cameras = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified).devices
        if selectedCameraID == nil { selectedCameraID = cameras.first?.uniqueID }
    }

    private func configure() {
        guard let id = selectedCameraID, let device = AVCaptureDevice(uniqueID: id),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        session.sessionPreset = .medium       // preview only; small = cheap
        session.inputs.forEach { session.removeInput($0) }
        if session.canAddInput(input) { session.addInput(input) }
        session.commitConfiguration()
    }

    // MARK: Mic meter (no recording; RMS of the input tap)

    private func startMic() {
        Task {
            guard await AVCaptureDevice.requestAccess(for: .audio), wantRunning else { return }
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            let throttle = Throttle()
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let ch = buffer.floatChannelData?[0] else { return }
                let n = Int(buffer.frameLength)
                var sum: Float = 0
                for i in 0..<n { sum += ch[i] * ch[i] }
                let rms = sqrt(sum / Float(max(n, 1)))
                let level = min(1, max(0, (20 * log10(max(rms, 1e-6)) + 50) / 50))  // -50 dB … 0 dB
                guard throttle.allow(interval: 1.0 / 15) else { return }          // throttle UI
                Task { @MainActor in self?.micLevel = level }
            }
            try? engine.start()
            audioEngine = engine
        }
    }

    private func stopMic() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        micLevel = 0
    }
}

/// AVCaptureVideoPreviewLayer in an NSView — frames never pass through SwiftUI.
/// Mirroring is a flip of the preview layer itself, so it's correct from the first frame
/// (the capture connection doesn't exist yet when the page appears).
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    var mirrored: Bool
    var running: Bool

    func makeNSView(context: Context) -> PreviewNSView {
        let v = PreviewNSView(session: session)
        v.mirrored = mirrored
        return v
    }

    func updateNSView(_ v: PreviewNSView, context: Context) {
        v.mirrored = mirrored
        v.applyMirror()          // also re-run when `running` flips: the connection may exist now
    }
}

final class PreviewNSView: NSView {
    let preview: AVCaptureVideoPreviewLayer
    var mirrored = true { didSet { if oldValue != mirrored { applyMirror() } } }

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        layer?.addSublayer(preview)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        CATransaction.commit()
        applyMirror()
    }

    func applyMirror() {
        // Never let the connection mirror on its own; we do it with the transform.
        if let c = preview.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = false
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.setAffineTransform(mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
        CATransaction.commit()
    }
}

/// Audio-thread-only rate limiter for UI updates.
private final class Throttle: @unchecked Sendable {
    private var last = Date.distantPast
    func allow(interval: TimeInterval) -> Bool {
        let now = Date()
        guard now.timeIntervalSince(last) > interval else { return false }
        last = now
        return true
    }
}
