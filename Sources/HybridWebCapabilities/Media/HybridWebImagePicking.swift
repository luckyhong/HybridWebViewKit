import HybridWebUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Lets the user choose images for a page.
@MainActor
public protocol HybridWebImagePicking: AnyObject {
    /// - Returns: The encoded data of each chosen image (any format ImageIO reads), empty when the user
    ///   cancelled. Must dismiss its UI when the calling task is cancelled.
    func pickImageData(maxCount: Int) async -> [Data]
}

/// Picks images with `PHPickerViewController`, which needs no photo library permission.
@MainActor
public final class HybridWebSystemImagePicker: NSObject, HybridWebImagePicking, PHPickerViewControllerDelegate {
    public weak var viewController: UIViewController?
    private var completion: (([Data]) -> Void)?

    public init(viewController: UIViewController?) {
        self.viewController = viewController
    }

    public func pickImageData(maxCount: Int) async -> [Data] {
        guard completion == nil, let presenter = viewController, presenter.viewIfLoaded?.window != nil else {
            return []
        }
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = maxCount
        let picker = PHPickerViewController(configuration: configuration)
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
                self?.finish(with: [])
            }
        }
    }

    private func finish(with images: [Data]) {
        let completion = completion
        self.completion = nil
        completion?(images)
    }

    public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard completion != nil else { return }
        let providers = results.map(\.itemProvider)
        Task {
            var images: [Data] = []
            for provider in providers {
                if let data = await Self.loadData(from: provider) {
                    images.append(data)
                }
            }
            finish(with: images)
        }
    }

    private static func loadData(from provider: NSItemProvider) async -> Data? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
