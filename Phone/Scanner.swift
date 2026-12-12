import AVFoundation
import SwiftUI

struct Scanner: UIViewRepresentable {
    let found: (Invitation) -> Void
    let failed: () -> Void

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var video: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var observation: NSKeyValueObservation?

        func trackRotation(of camera: AVCaptureDevice) {
            let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: video)
            rotation = coordinator
            observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview,
                                              options: [.initial, .new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                DispatchQueue.main.async {
                    guard let connection = self?.video.connection,
                          connection.isVideoRotationAngleSupported(angle) else { return }
                    connection.videoRotationAngle = angle
                }
            }
        }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "NearMic.scanner")
        var active = true
        let owner: Scanner

        init(_ owner: Scanner) { self.owner = owner }

        func start(preview: Preview) {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                self?.queue.async { [weak self] in
                    guard let self, self.active else { return }
                    let metadata = AVCaptureMetadataOutput()
                    guard allowed, let camera = AVCaptureDevice.default(for: .video),
                          let input = try? AVCaptureDeviceInput(device: camera),
                          self.session.canAddInput(input), self.session.canAddOutput(metadata)
                    else { DispatchQueue.main.async { self.owner.failed() }; return }
                    self.session.addInput(input)
                    self.session.addOutput(metadata)
                    metadata.setMetadataObjectsDelegate(self, queue: .main)
                    metadata.metadataObjectTypes = [.qr]
                    self.session.startRunning()
                    DispatchQueue.main.async { preview.trackRotation(of: camera) }
                }
            }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            for case let qr as AVMetadataMachineReadableCodeObject in objects {
                if let code = qr.stringValue, let invite = Invitation(code: code) {
                    owner.found(invite)
                    return
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.video.videoGravity = .resizeAspectFill
        view.video.session = context.coordinator.session
        context.coordinator.start(preview: view)
        return view
    }
    func updateUIView(_ view: Preview, context: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator: Coordinator) {
        coordinator.queue.async {
            coordinator.active = false
            coordinator.session.stopRunning()
        }
    }
}
