import UIKit
#if !targetEnvironment(macCatalyst)
import AppIntents

@available(iOS 16.0, *)
struct OpenCarWithinIntent: AppIntent {
    static let title: LocalizedStringResource = "打开 CarWithin"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        // Shortcuts brings the app forward. Projection follows its own settings.
        .result()
    }
}

@available(iOS 16.0, *)
struct StartCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "启动本机 CarPlay"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        if let url = URL(string: "carwithin://start") {
            _ = await UIApplication.shared.open(url, options: [:])
        }
        return .result()
    }
}

@available(iOS 16.0, *)
struct StopCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "停止本机 CarPlay"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        if let url = URL(string: "carwithin://stop") {
            _ = await UIApplication.shared.open(url, options: [:])
        }
        return .result()
    }
}

@available(iOS 16.0, *)
struct CarWithinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenCarWithinIntent(), phrases: ["打开 \(.applicationName)"],
                    shortTitle: "打开 CarWithin", systemImageName: "car.side")
        AppShortcut(intent: StartCarPlayIntent(), phrases: ["在 \(.applicationName) 启动本机 CarPlay"],
                    shortTitle: "启动 CarPlay", systemImageName: "carplay")
        AppShortcut(intent: StopCarPlayIntent(), phrases: ["在 \(.applicationName) 停止本机 CarPlay"],
                    shortTitle: "停止 CarPlay", systemImageName: "stop.circle")
        AppShortcut(intent: StartProjectionShortcutIntent(), phrases: ["用 \(.applicationName) 锁屏启动投屏"],
                    shortTitle: "锁屏启动投屏", systemImageName: "car.fill")
        AppShortcut(intent: StopProjectionShortcutIntent(), phrases: ["用 \(.applicationName) 锁屏停止投屏"],
                    shortTitle: "锁屏停止投屏", systemImageName: "car.slash")
    }
}
#endif

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Receiver", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private weak var receiverController: ReceiverViewController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let controller = ReceiverViewController()
        receiverController = controller
        let navigation = UINavigationController(rootViewController: controller)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.tintColor = .systemBlue
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window
        if let url = connectionOptions.urlContexts.first?.url { controller.handleProjectionURL(url) }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { receiverController?.handleProjectionURL(url) }
    }
}
