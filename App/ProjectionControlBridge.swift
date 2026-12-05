// SPDX-License-Identifier: AGPL-3.0-only
//
// 控制中心 ↔ 主 App 的桥：共享状态放 App Group，事件用 Darwin 通知传递。
// 控制中心的 AppIntent 只写一个布尔值并广播，主 App 收到后真正启停投屏，
// 所以点按钮不需要把 App 切到前台。App 需在运行（前台或后台保活）才生效。

import Foundation
#if os(iOS) && !targetEnvironment(macCatalyst)
import WidgetKit
#endif

enum ProjectionControlBridge {
    static let appGroupIdentifier = "group.com.boos4721.CarWithin"
    static let requestedRunningKey = "projectionControlRequestedRunning"
    static let darwinNotificationName = "com.boos4721.CarWithin.projectionControl"
    static let controlKind = "com.boos4721.CarWithin.projection"

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupIdentifier) }

    /// 控制中心希望投屏处于什么状态。主 App 会把它当作唯一的目标状态。
    static var requestedRunning: Bool {
        get { defaults?.bool(forKey: requestedRunningKey) ?? false }
        set {
            defaults?.set(newValue, forKey: requestedRunningKey)
            defaults?.synchronize()
            post()
        }
    }

    /// 让控制中心重绘（ControlWidgetToggle 的 isOn 是渲染时读取的）。
    static func reloadControl() {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadControls(ofKind: controlKind)
        }
        #endif
    }

    static func post() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(darwinNotificationName as CFString),
            nil, nil, true)
    }
}

/// 观察 Darwin 通知；回调统一抛到主线程。
final class ProjectionControlObserver {
    private let handler: () -> Void

    init(handler: @escaping () -> Void) {
        self.handler = handler
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<ProjectionControlObserver>.fromOpaque(observer)
                    .takeUnretainedValue()
                    .fire()
            },
            ProjectionControlBridge.darwinNotificationName as CFString,
            nil,
            .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(ProjectionControlBridge.darwinNotificationName as CFString),
            nil)
    }

    fileprivate func fire() {
        DispatchQueue.main.async { [handler] in handler() }
    }
}
