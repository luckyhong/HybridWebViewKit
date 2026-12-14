import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let context = DemoContext()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let home = HomeViewController(context: context)
        let navigation = UINavigationController(rootViewController: home)
        navigation.navigationBar.prefersLargeTitles = true
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window

        // `-DemoID <id>` opens a demo at launch, for example to take screenshots:
        // xcrun simctl launch booted com.example.HybridWebDemo -DemoID bridge-basics
        if let id = UserDefaults.standard.string(forKey: "DemoID"), let demo = DemoCatalog.demo(withID: id) {
            home.open(demo, animated: false)
        }
    }
}
