import SwiftUI
import AVFoundation
import Vision
import CoreImage

// MARK: - Receipt camera capture view (iOS)

struct ReceiptCameraView: View {
    @StateObject private var cameraViewModel = ReceiptCameraViewModel()
    @State private var showingResult = false
    @State private var recognizedText = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            ReceiptCameraPreview(session: cameraViewModel.session)
                .ignoresSafeArea()

            VStack {
                Spacer()

                VStack(spacing: 12) {
                    Text("Position receipt in frame")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Tap to capture")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .background(Color.black.opacity(0.6))
                .cornerRadius(12)

                Spacer().frame(height: 30)

                Button {
                    Task {
                        await cameraViewModel.captureAndRecognize()
                        recognizedText = cameraViewModel.recognizedText
                        showingResult = !recognizedText.isEmpty
                    }
                } label: {
                    RoundedRectangle(cornerRadius: 40)
                        .fill(Color.white)
                        .frame(width: 72, height: 72)
                        .overlay(
                            RoundedRectangle(cornerRadius: 36)
                                .stroke(Color.black, lineWidth: 4)
                        )
                }
                .disabled(cameraViewModel.isBusy)

                if cameraViewModel.isBusy {
                    ProgressView()
                        .scaleEffect(1.2)
                }

                Spacer().frame(height: 30)
            }
        }
        .onAppear {
            Task { await cameraViewModel.start() }
        }
        .onDisappear {
            cameraViewModel.stop()
        }
        .sheet(isPresented: $showingResult) {
            ReceiptResultView(text: recognizedText) { confirmed in
                if confirmed {
                    showingResult = false
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Camera preview

struct ReceiptCameraPreview: UIViewControllerRepresentable {
    let session: AVCaptureSession

    func makeUIViewController(context: Context) -> CameraPreviewViewController {
        CameraPreviewViewController(session: session)
    }

    func updateUIViewController(_ viewController: CameraPreviewViewController, context: Context) {}
}

final class CameraPreviewViewController: UIViewController {
    private let previewLayer = AVCaptureVideoPreviewLayer()

    init(session: AVCaptureSession) {
        super.init(nibName: nil, bundle: nil)
        previewLayer.session = session
        previewLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.layer.addSublayer(previewLayer)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = view.bounds
    }
}

// MARK: - Camera view model

@MainActor
final class ReceiptCameraViewModel: ObservableObject {
    let session = AVCaptureSession()
    @Published var isBusy = false
    @Published var recognizedText = ""

    private var output: AVCapturePhotoOutput?
    private var photoDelegate: PhotoCaptureDelegate?

    func start() async {
        guard session.inputs.isEmpty else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.addInput(input)

        output = AVCapturePhotoOutput()
        if let output, session.canAddOutput(output) {
            session.addOutput(output)
        }

        // Start running on a background queue to avoid blocking MainActor
        let sessionToStart = session
        Task.detached(priority: .userInitiated) {
            sessionToStart.startRunning()
        }
    }

    func stop() {
        session.stopRunning()
    }

    func capturePhoto() async -> CGImage? {
        guard !isBusy,
              let output,
              let connection = output.connection(with: AVMediaType.video),
              connection.isEnabled else { return nil }

        return await withCheckedContinuation { continuation in
            let delegate = PhotoCaptureDelegate { image in
                continuation.resume(returning: image)
            }
            self.photoDelegate = delegate
            let settings = AVCapturePhotoSettings()
            output.capturePhoto(with: settings, delegate: delegate)
        }
    }

    func captureAndRecognize() async {
        isBusy = true
        defer { isBusy = false }
        
        guard let image = await capturePhoto() else { return }
        await recognizeReceipt(image: image)
    }

    func recognizeReceipt(image: CGImage) async {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
            var lines: [String] = []
            for observation in request.results ?? [] {
                lines.append(observation.topCandidates(1).first?.string ?? "")
            }
            recognizedText = lines.joined(separator: "\n")
        } catch {
            recognizedText = "OCR failed: \(error.localizedDescription)"
        }
    }

    deinit {
        // AVCaptureSession.stopRunning() is thread-safe
        session.stopRunning()
    }
}

// MARK: - Photo capture delegate

final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private static let ciContext = CIContext()
    private var continuation: ((CGImage?) -> Void)?

    init(completion: @escaping (CGImage?) -> Void) {
        self.continuation = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil,
              let imageData = photo.fileDataRepresentation(),
              let ciImage = CIImage(data: imageData),
              let cgImage = PhotoCaptureDelegate.ciContext.createCGImage(ciImage, from: ciImage.extent) else {
            continuation?(nil)
            self.continuation = nil
            return
        }
        continuation?(cgImage)
        self.continuation = nil
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        // Resume with nil if capture failed and processing callback never fired
        if let continuation = continuation, error != nil {
            continuation(nil)
            self.continuation = nil
        }
    }
}

// MARK: - Receipt result view

struct ReceiptResultView: View {
    let text: String
    let onConfirm: (Bool) -> Void
    @State private var editedText: String

    init(text: String, onConfirm: @escaping (Bool) -> Void) {
        self.text = text
        self.onConfirm = onConfirm
        _editedText = State(initialValue: text)
    }

    var body: some View {
        NavigationStack {
            VStack {
                TextEditor(text: $editedText)
                    .font(.system(.body, design: .monospaced))
                    .padding()
                Spacer()
            }
            .navigationTitle("Recognized Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { onConfirm(false) }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Confirm") { onConfirm(true) }
                }
            }
        }
    }
}
