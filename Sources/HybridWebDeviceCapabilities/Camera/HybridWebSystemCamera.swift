import HybridWebCapabilities
import HybridWebUI
import UIKit

/// Takes photos with `UIImagePickerController`.
@MainActor
public final class HybridWebSystemCamera: NSObject, HybridWebCameraCapturing,
    UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    public weak var viewController: UIViewController?
    private var completion: ((Data?) -> Void)?

    public init(viewController: UIViewController?) {
        self.viewController = viewController
    }

    public var isCameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    public func captureImageData() async -> Data? {
        guard completion == nil, isCameraAvailable, let presenter = viewController,
              presenter.viewIfLoaded?.window != nil else { return nil }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = self
        let handle = HybridWebPresentedHandle(picker)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                completion = { continuation.resume(returning: $0) }
                HybridWebAlertPresentation.topmost(from: presenter).present(picker, animated: true)
            }
        } onCancel: {
            // A programmatic dismissal does not reach the delegate; answer here.
            Task { @MainActor [weak self] in
                handle.dismiss()
                self?.finish(with: nil)
            }
        }
    }

    public func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        picker.dismiss(animated: true)
        let image = info[.originalImage] as? UIImage
        finish(with: image?.jpegData(compressionQuality: 0.95))
    }

    public func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        finish(with: nil)
    }

    private func finish(with data: Data?) {
        let completion = completion
        self.completion = nil
        completion?(data)
    }
}
