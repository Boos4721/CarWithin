// SPDX-License-Identifier: AGPL-3.0-only
//
// 快捷指令动作：启动 / 停止投屏。
// 与快捷指令的「Wi-Fi 加入 / 断开」自动化配合使用：
// 动作本身不打开 App（openAppWhenRun = false），只写 App Group 并发 Darwin
// 通知，由后台驻留的 App 真正启停——锁屏下同样可用。

#if !targetEnvironment(macCatalyst)
import AppIntents

@available(iOS 16.0, *)
struct StartProjectionShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "启动 CarWithin 投屏"
    static var description = IntentDescription("在后台启动 CarWithin 的本机投屏服务，不打开 App。")
    static var openAppWhenRun: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    func perform() async throws -> some IntentResult {
        ProjectionControlBridge.requestedRunning = true
        ProjectionControlBridge.reloadControl()
        return .result()
    }
}

@available(iOS 16.0, *)
struct StopProjectionShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "停止 CarWithin 投屏"
    static var description = IntentDescription("在后台停止 CarWithin 的本机投屏服务。")
    static var openAppWhenRun: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    func perform() async throws -> some IntentResult {
        ProjectionControlBridge.requestedRunning = false
        ProjectionControlBridge.reloadControl()
        return .result()
    }
}

#endif
