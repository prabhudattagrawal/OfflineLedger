import SwiftUI
import AVFoundation
import SwiftData

// MARK: - Receipt camera capture view (iOS)

struct ReceiptCameraView: View {
    @StateObject private var cameraViewModel = ReceiptCameraViewModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let draft = cameraViewModel.draft {
                ReceiptResultView(
                    draft: draft,
                    onCancel: {
                        cameraViewModel.draft = nil
                        Task { await cameraViewModel.start() }
                    },
                    onSaved: { dismiss() }
                )
            } else {
                cameraContent
            }
        }
        .task {
            await cameraViewModel.start()
        }
        .onDisappear {
            cameraViewModel.stop()
        }
    }

    @ViewBuilder
    private var cameraContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch cameraViewModel.state {
            case .idle, .requesting:
                ProgressView("Starting camera…")
                    .tint(.white)
                    .foregroundStyle(.white)

            case .unavailable(let message):
                VStack(spacing: 16) {
                    Image(systemName: "camera.fill")
                        .font(.largeTitle)
                    Text(message)
                        .multilineTextAlignment(.center)
                    Button("Close") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(28)
                .foregroundStyle(.white)

            case .ready, .capturing:
                ReceiptCameraPreview(session: cameraViewModel.session)
                    .ignoresSafeArea()

                VStack {
                    HStack {
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title)
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(.white)
                        }
                        .accessibilityLabel("Close scanner")
                        .padding()
                    }

                    Spacer()

                    VStack(spacing: 6) {
                        Text("Position receipt in frame")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("Tap the shutter to capture")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(12)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))

                    Spacer().frame(height: 24)

                    Button {
                        Task { await cameraViewModel.captureAndRecognize() }
                    } label: {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 72, height: 72)
                            .overlay(
                                Circle()
                                    .stroke(Color.black, lineWidth: 4)
                                    .padding(6)
                            )
                    }
                    .disabled(cameraViewModel.state == .capturing)
                    .accessibilityLabel("Capture receipt")

                    if cameraViewModel.state == .capturing {
                        ProgressView("Reading receipt…")
                            .tint(.white)
                            .foregroundStyle(.white)
                            .padding(.top, 8)
                    }

                    Spacer().frame(height: 28)
                }
            }
        }
        .alert("Could Not Read Receipt", isPresented: Binding(
            get: { cameraViewModel.captureError != nil },
            set: { if !$0 { cameraViewModel.captureError = nil } }
        )) {
            Button("OK", role: .cancel) { cameraViewModel.captureError = nil }
        } message: {
            Text(cameraViewModel.captureError ?? "")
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

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.layer.addSublayer(previewLayer)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = view.bounds
    }
}

// MARK: - Receipt draft

struct ReceiptDraft: Identifiable, Equatable {
    let id = UUID()
    var merchant: String
    var description: String
    var amount: String
    var date: String
    var rawText: String
    var containsNonINRCurrency: Bool
    var assumesINR: Bool
}

// MARK: - Camera view model

@MainActor
final class ReceiptCameraViewModel: ObservableObject {
    enum CameraState: Equatable {
        case idle
        case requesting
        case ready
        case capturing
        case unavailable(String)
    }

    let session = AVCaptureSession()
    @Published var state: CameraState = .idle
    @Published var draft: ReceiptDraft?
    @Published var captureError: String?

    private var output: AVCapturePhotoOutput?
    private var photoDelegate: PhotoCaptureDelegate?
    private let sessionQueue = DispatchQueue(label: "com.malhuwan.offlineledger.camera.session")
    private var lifecycleGeneration = 0

    func start() async {
        if state == .requesting || state == .capturing { return }
        if case .unavailable = state { return }
        if session.inputs.isEmpty == false, session.isRunning, state == .ready { return }

        let generation = lifecycleGeneration
        state = .requesting

        let authorized: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorized = true
        case .notDetermined:
            authorized = await AVCaptureDevice.requestAccess(for: .video)
        default:
            authorized = false
        }

        guard generation == lifecycleGeneration else { return }
        guard authorized else {
            state = .unavailable("Camera access is off. Enable Camera for OfflineLedger in Settings, or add the transaction manually.")
            return
        }

        guard configureSessionIfNeeded() else { return }
        await startSessionOnQueue()

        guard generation == lifecycleGeneration else {
            await stopSessionOnQueue()
            return
        }
        state = .ready
    }

    private func configureSessionIfNeeded() -> Bool {
        guard session.inputs.isEmpty else { return true }

        session.beginConfiguration()
        session.sessionPreset = .photo
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            state = .unavailable("No camera is available on this device. Add the transaction manually, or run OfflineLedger on an iPhone.")
            return false
        }
        session.addInput(input)

        let photoOutput = AVCapturePhotoOutput()
        guard session.canAddOutput(photoOutput) else {
            state = .unavailable("The camera could not be configured. Try again, or add the transaction manually.")
            return false
        }
        session.addOutput(photoOutput)
        output = photoOutput
        return true
    }

    private func startSessionOnQueue() async {
        let captureSession = session
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if !captureSession.isRunning {
                    captureSession.startRunning()
                }
                continuation.resume()
            }
        }
    }

    private func stopSessionOnQueue() async {
        let captureSession = session
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if captureSession.isRunning {
                    captureSession.stopRunning()
                }
                continuation.resume()
            }
        }
    }

    /// Stops the camera and invalidates any in-flight start. Called when the
    /// scanner sheet goes away.
    func stop() {
        lifecycleGeneration += 1
        let captureSession = session
        sessionQueue.async {
            if captureSession.isRunning {
                captureSession.stopRunning()
            }
        }
    }

    private func capturePhoto() async -> Data? {
        guard session.isRunning,
              let output,
              let connection = output.connection(with: .video),
              connection.isEnabled else { return nil }

        let data: Data? = await withCheckedContinuation { continuation in
            let delegate = PhotoCaptureDelegate { data in
                continuation.resume(returning: data)
            }
            self.photoDelegate = delegate
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: delegate)
        }
        photoDelegate = nil
        return data
    }

    func captureAndRecognize() async {
        guard state == .ready else { return }
        state = .capturing
        captureError = nil

        guard let data = await capturePhoto() else {
            captureError = "The photo could not be captured. Try again, or add the transaction manually."
            state = .ready
            return
        }

        do {
            let recognition = try await ReceiptOCR.read(
                data: data,
                isPDF: false,
                maximumPDFPages: 1,
                engine: .vision
            )
            let aiFields = await ReceiptAI.extractFields(from: recognition.text)
            let values = ReceiptFieldParser.applySuggestions(
                from: recognition.text,
                parsedFields: aiFields,
                hints: recognition.hints
            )
            await stopSessionOnQueue()
            draft = ReceiptDraft(
                merchant: values.merchant,
                description: values.description,
                amount: values.amount,
                date: values.date,
                rawText: recognition.text,
                containsNonINRCurrency: values.containsNonINRCurrency,
                assumesINR: values.assumesINR
            )
        } catch {
            captureError = error.localizedDescription
        }
        state = .ready
    }
}

// MARK: - Photo capture delegate

final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let lock = NSLock()
    private var completion: ((Data?) -> Void)?
    private var timeoutItem: DispatchWorkItem?

    init(timeout: TimeInterval = 15, completion: @escaping (Data?) -> Void) {
        self.completion = completion
        super.init()
        let item = DispatchWorkItem { [weak self] in
            self?.finish(nil)
        }
        timeoutItem = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout, execute: item)
    }

    private func finish(_ data: Data?) {
        lock.lock()
        let completion = self.completion
        self.completion = nil
        let timeoutItem = self.timeoutItem
        self.timeoutItem = nil
        lock.unlock()
        timeoutItem?.cancel()
        completion?(data)
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil,
              let data = photo.fileDataRepresentation() else {
            finish(nil)
            return
        }
        finish(data)
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if error != nil {
            finish(nil)
        }
    }
}

// MARK: - Receipt result view

struct ReceiptResultView: View {
    let draft: ReceiptDraft
    let onCancel: () -> Void
    let onSaved: () -> Void

    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var store: LedgerStore
    @Query(sort: \AccountModel.name) private var storedAccounts: [AccountModel]
    @Query(sort: \CategoryModel.name) private var storedCategories: [CategoryModel]

    @State private var merchant: String
    @State private var details: String
    @State private var amountText: String
    @State private var date: Date
    @State private var accountID = ""
    @State private var categoryID = ""
    @State private var errorMessage: String?

    init(draft: ReceiptDraft, onCancel: @escaping () -> Void, onSaved: @escaping () -> Void) {
        self.draft = draft
        self.onCancel = onCancel
        self.onSaved = onSaved
        _merchant = State(initialValue: draft.merchant)
        _details = State(initialValue: draft.description)
        _amountText = State(initialValue: draft.amount)
        // A misread year can fall outside the supported range; use today then.
        let parsedDate = ledgerParseISODate(draft.date)
            .flatMap { LedgerDate.supportedRange.contains($0) ? $0 : nil }
        _date = State(initialValue: parsedDate ?? Date())
    }

    private var profileID: String { auth.currentProfileID ?? "" }

    private var accounts: [AccountModel] {
        storedAccounts.filter { $0.profileID == profileID && !$0.archived && ($0.deletedAt ?? "").isEmpty }
    }

    private var expenseCategories: [CategoryModel] {
        storedCategories.filter {
            $0.profileID == profileID && $0.type == "expense" && !$0.archived && ($0.deletedAt ?? "").isEmpty
        }
    }

    private var trimmedTitle: String {
        let detail = details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !detail.isEmpty { return detail }
        return merchant.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedTitle.isEmpty
            && (ledgerParseDecimal(amountText) ?? 0) > 0
            && accounts.contains { $0.id == accountID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Receipt details") {
                    TextField("Merchant", text: $merchant)
                        .noAutocapitalization()
                        .limitLedgerText($merchant)
                    TextField("Description", text: $details)
                        .noAutocapitalization()
                        .limitLedgerText($details)
                    TextField("Total (INR)", text: $amountText)
                        .keyboardType(.decimalPad)
                        .noAutocapitalization()
                    DatePicker("Date", selection: $date, in: LedgerDate.supportedRange,
                               displayedComponents: .date)
                }

                Section("Account") {
                    if accounts.isEmpty {
                        Text("No accounts available. Add an account from the dashboard first.")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Account", selection: $accountID) {
                            Text("Select account").tag("")
                            ForEach(accounts, id: \.id) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                    }
                }

                Section("Category") {
                    Picker("Category", selection: $categoryID) {
                        ForEach(expenseCategories, id: \.id) { category in
                            Text(category.name).tag(category.id)
                        }
                    }
                }

                if draft.containsNonINRCurrency || draft.assumesINR {
                    Section {
                        Text(draft.containsNonINRCurrency
                             ? "This receipt appears to use a non-INR currency. It will be saved in INR — check the amount before saving."
                             : "No currency marker was recognised; this receipt is treated as INR. Check the total before saving.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.callout)
                    }
                }
            }
            .navigationTitle("Review Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
            .onAppear {
                if accountID.isEmpty {
                    accountID = accounts.first?.id ?? ""
                }
                if categoryID.isEmpty {
                    categoryID = expenseCategories.first?.id ?? ""
                }
            }
            .task {
                if let suggestion = await store.suggestCategory(
                    merchant: draft.merchant, description: draft.description
                ) {
                    categoryID = suggestion
                }
            }
        }
    }

    private func save() {
        let title = trimmedTitle
        guard !title.isEmpty else {
            errorMessage = "Enter a merchant or description."
            return
        }
        guard let amount = ledgerParseDecimal(amountText), amount > 0 else {
            errorMessage = "Enter a total greater than zero, for example 250 or 250.50."
            return
        }
        guard auth.enforceSessionValidity() else {
            errorMessage = "Your session expired. Sign in again."
            return
        }
        guard let account = accounts.first(where: { $0.id == accountID }) else {
            errorMessage = "Choose an account. If there are none, add an account from the dashboard first."
            return
        }
        guard let category = expenseCategories.first(where: { $0.id == categoryID }) else {
            errorMessage = "Choose an expense category."
            return
        }
        guard !profileID.isEmpty else {
            errorMessage = "Sign in again to save this receipt."
            return
        }

        let now = LedgerDate.timestampString(from: Date())
        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let transaction = TransactionModel(
            id: UUID().uuidString.lowercased(),
            type: "expense",
            title: title,
            note: "",
            amount: amount,
            date: date,
            currency: account.currency,
            accountId: account.id,
            categoryId: category.id,
            subcategory: nil,
            payee: trimmedMerchant.isEmpty ? nil : trimmedMerchant,
            tags: ["receipt"],
            paymentMethod: nil,
            attachment: nil,
            time: nil,
            timezone: nil,
            createdAt: now,
            updatedAt: now,
            source: "receipt",
            deletedAt: nil,
            principalAmount: nil,
            interestAmount: nil,
            loanId: nil,
            transferId: nil,
            transferToAccountId: nil,
            relatedTransactionId: nil,
            generation: UUID(),
            syncUpdatedAt: Date(),
            profileID: profileID
        )
        do {
            try LedgerDataService.insertValidated(transaction, into: modelContext)
            Task { await store.load() }
            onSaved()
        } catch {
            errorMessage = "Could not save the transaction: \(error.localizedDescription)"
        }
    }
}
