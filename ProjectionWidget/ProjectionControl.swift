// SPDX-License-Identifier: AGPL-3.0-only
//
// 控制中心控件（iOS 18+）。按钮不会打开 App：AppIntent 只把目标状态写进
// App Group 并广播 Darwin 通知，由后台驻留的主 App 真正启停投屏。
//
// ControlWidgetToggle 的 isOn 只接受静态 Bool，没有 provider 版本；
// 因此渲染时读 App Group 里的目标状态，并在状态变化后调用
// ControlCenter.reloadControls 触发重绘，让开关显示当前状态。

#if os(iOS) && !targetEnvironment(macCatalyst)
import AppIntents
import SwiftUI
import WidgetKit

/// 开关控件使用的设置意图：系统把目标状态放进 value。
@available(iOS 18.0, *)
struct SetProjectionIntent: AppIntent, SetValueIntent {
    static var title: LocalizedStringResource = "切换 CarWithin 投屏"
    /// 只服务于控制中心开关，不在快捷指令里重复出现。
    static var isDiscoverable: Bool { false }
    static var description = IntentDescription("在后台启动或停止 CarWithin 的本机投屏服务。")
    static var openAppWhenRun: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "运行")
    var value: Bool

    func perform() async throws -> some IntentResult {
        ProjectionControlBridge.requestedRunning = value
        ProjectionControlBridge.reloadControl()
        return .result()
    }
}

@available(iOS 18.0, *)
struct ProjectionControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ProjectionControlBridge.controlKind) {
            ControlWidgetToggle("CarWithin 投屏",
                                isOn: ProjectionControlBridge.requestedRunning,
                                action: SetProjectionIntent()) { isOn in
                Label(isOn ? "投屏中" : "已停止", systemImage: isOn ? "car.fill" : "car")
            }
        }
        .displayName("CarWithin 投屏")
        .description("启动或停止 CarWithin 的本机投屏服务")
    }
}
#endif
