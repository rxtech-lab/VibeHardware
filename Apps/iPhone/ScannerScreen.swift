import AVFoundation
import SwiftUI
import VisionKit

struct ScannerScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var permitted = false
    @State private var problem: String?
    var scanned: (String) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if let problem {
                    ContentUnavailableView {
                        Label("Scanner unavailable", systemImage: "camera.fill")
                    } description: {
                        Text(problem)
                    } actions: {
                        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            }
                        }
                        Button("Back to Designs") { dismiss() }
                    }
                } else if permitted {
                    CameraScanner(scanned: scanned) {
                        problem = "Camera access was interrupted. Close this sheet and try again."
                    }
                    .overlay(alignment: .bottom) {
                        Text("Point your camera at the code on your Mac.")
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .padding()
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                            .padding(24)
                    }
                } else {
                    ProgressView("Preparing camera…")
                }
            }
            .navigationTitle("Scan QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.error, trigger: problem) { _, problem in problem != nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                guard DataScannerViewController.isSupported else {
                    problem = "This device doesn’t support scanning. You can still explore the example offline."
                    return
                }
                guard await AVCaptureDevice.requestAccess(for: .video) else {
                    problem = "Allow camera access to scan a pairing code, or explore the example offline."
                    return
                }
                guard DataScannerViewController.isAvailable else {
                    problem = "The camera is busy. Close the scanner and try again."
                    return
                }
                permitted = true
            }
        }
    }
}

private struct CameraScanner: UIViewControllerRepresentable {
    let scanned: (String) -> Void
    let failed: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                    recognizesMultipleItems: false, isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        Task { @MainActor in
            do { try controller.startScanning() } catch { failed() }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
        controller.delegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let owner: CameraScanner
        private var consumed = false
        init(_ owner: CameraScanner) { self.owner = owner }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !consumed else { return }
            for case let .barcode(code) in addedItems {
                guard let value = code.payloadStringValue else { continue }
                consumed = true
                dataScanner.stopScanning()
                owner.scanned(value)
                return
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            owner.failed()
        }
    }
}
