import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CameraPhotoButton: View {
    let title: String
    let onCapture: (Data) -> Void
    @State private var showingCamera = false
    @State private var requestingPermission = false
    @State private var failure: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button {
                openCamera()
            } label: {
                Label(title, systemImage: "camera")
            }
            .buttonStyle(.borderless)
            .disabled(requestingPermission)
            .fullScreenCover(isPresented: $showingCamera) {
                StillCameraPicker { image in
                    showingCamera = false
                    guard let image else { return }
                    if let data = image.jpegData(compressionQuality: 0.95) {
                        onCapture(data)
                    } else {
                        failure = "无法读取拍摄的照片，请重试。"
                    }
                }
                .ignoresSafeArea()
            }
            .alert("相机", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                    Button("打开设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                Button("关闭", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
        }
    }

    private func openCamera() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .authorized {
            showingCamera = true
        } else if status == .notDetermined {
            requestingPermission = true
            Task {
                defer { requestingPermission = false }
                if await AVCaptureDevice.requestAccess(for: .video) {
                    showingCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
                } else {
                    showPermissionFailure()
                }
            }
        } else {
            showPermissionFailure()
        }
    }

    private func showPermissionFailure() {
        failure = "当前无法使用相机。你仍可从相册选择照片，或在系统设置中检查相机权限。"
    }
}

private struct StillCameraPicker: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void

        init(finish: @escaping (UIImage?) -> Void) { self.finish = finish }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }

        func imagePickerController(
            _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}
