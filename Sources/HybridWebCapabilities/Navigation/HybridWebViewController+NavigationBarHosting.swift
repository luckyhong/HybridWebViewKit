import HybridWebUI
import UIKit

extension HybridWebViewController: HybridWebNavigationBarHosting {
    /// Shows page buttons on the right of the navigation bar, first button outermost.
    public func setPageButtons(_ buttons: [HybridWebNavigationButton], onTap: @escaping @MainActor (String) -> Void) {
        navigationItem.rightBarButtonItems = buttons.map { button in
            let image = button.systemImage.flatMap { UIImage(systemName: $0) }
            let action = UIAction(title: button.title ?? "", image: image) { _ in onTap(button.id) }
            let item = UIBarButtonItem(primaryAction: action)
            item.accessibilityLabel = button.title ?? button.systemImage
            return item
        }
    }

    public func setBackInterception(_ handler: (@MainActor () -> Void)?) {
        // A host that owns the navigation bar has no coordinator to intercept the back button.
        guard managesNavigationItem else { return }
        navigationItemCoordinator.backInterceptionHandler = handler
    }
}
