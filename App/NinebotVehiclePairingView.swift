import SwiftUI
import UIKit

struct NinebotVehiclePairingView: View {
    @ObservedObject var connection: NinebotVehicleConnection
    let locked: Bool
    @Environment(\.openURL) private var openURL
    @State private var vehicleToForget: NinebotVehicle?
    @State private var confirmsRemoval = false
    @State private var deviceToConfirm: NinebotVehicleConnection.Device?
    @State private var confirmsConnection = false
    @State private var pairingToConfirm: NinebotPairingTarget?
    @State private var confirmsPairing = false
    @State private var vehicleToRename: NinebotVehicle?
    @State private var showsRename = false
    @State private var editedName = ""
    @State private var showsOtherBluetooth = false
    @State private var copiedScanDiagnostics = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            content(now: ProcessInfo.processInfo.systemUptime)
        }
        .onDisappear { if !locked { connection.cancelPairing() } }
        .confirmationDialog("删除本机配对记录？", isPresented: $confirmsRemoval, titleVisibility: .visible,
                            presenting: vehicleToForget) { vehicle in
            Button("删除 \(vehicle.title)", role: .destructive) { connection.forgetVehicle(vehicle.id) }
        } message: { _ in
            Text("仅删除这台设备上的车辆记录和蓝牙密钥，不删除车辆官方账号绑定；其他车辆的记录保留。")
        }
        .alert("核对连接目标", isPresented: $confirmsConnection, presenting: deviceToConfirm) { device in
            Button("确认并连接") { if !locked { connection.connectForPairing(device) } }
            Button("取消", role: .cancel) {}
        } message: { device in
            Text("蓝牙名称：\(device.name)\n本机识别码：\(device.shortID)\n请先与自己的车辆核对。名称、信号和广播识别只能辅助判断；识别码不是车架号或蓝牙 MAC 地址。")
        }
        .alert("向这台车发送配对请求？", isPresented: $confirmsPairing, presenting: pairingToConfirm) { target in
            Button("发送请求") { if !locked { connection.beginPairing(confirmedTarget: target) } }
            Button("取消", role: .cancel) {}
        } message: { target in
            Text("蓝牙名称：\(target.bluetoothName)\n本机识别码：\(target.id.uuidString.suffix(6))\n确认后先等「车机已就绪」，再短按自己车辆上的 P 键，等待身份认证完成。")
        }
        .alert("车辆显示名称", isPresented: $showsRename) {
            TextField("最多 40 字，留空恢复蓝牙名称", text: $editedName)
            Button("保存") {
                if !locked, let vehicle = vehicleToRename { connection.renameVehicle(vehicle.id, to: editedName) }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("仅修改本机显示名称，原蓝牙名称继续用于车辆认证。") }

    }

    private func content(now: TimeInterval) -> some View {
        Form {
            statusSection
            handlebarMediaSection
            progressSection
            finderSection
            successSection
            pairingControls(now: now)
            scanDiagnosticsSection(now: now)
            savedVehiclesSection
        }
    }

    private var handlebarMediaSection: some View {
        Section("车把媒体按键（实验）") {
            Toggle("接收九号车把按键", isOn: Binding(
                get: { connection.handlebarMediaKeysEnabled },
                set: { connection.setHandlebarMediaKeysEnabled($0) }
            ))
            .disabled(locked)
            Label("按键映射", systemImage: "steeringwheel")
                .font(.subheadline.weight(.semibold))
            Text("上一曲 / 下一曲：左右移动焦点\n音量＋ / 音量－：上下移动焦点\n单击播放键：选择　·　双击：回到主页\n长按播放键：呼出 Siri")
                .font(.footnote)
            Text("启用后会向车辆发送媒体状态以激活按键上报。长按 Siri 需要车辆固件持续上报按键；功能仅适用于已验证的车型和固件。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var statusSection: some View {
        Section {
            Label(connection.presentation.title, systemImage: stateSymbol)
                .foregroundStyle(stateColor)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let name = connection.attemptName { Text("当前操作：" + name).font(.subheadline) }
            Text(connection.status).font(.subheadline).foregroundStyle(.secondary)
            if connection.isDisconnecting {
                Text("正在释放上一条蓝牙连接，请稍候…").font(.footnote).foregroundStyle(.secondary)
            }
            if locked {
                Label("CarPlay 连接期间保留当前车辆；停止后可添加、更换或检查配对。", systemImage: "lock.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if connection.presentation.isWorking { ProgressView().accessibilityLabel("车辆连接正在进行") }
            if connection.needsBluetoothSettings {
                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
    }

    @ViewBuilder private var progressSection: some View {
        if !locked, let current = connection.presentation.step {
            Section("配对进度") {
                Text("第 \(current.rawValue + 1) / 5 步 · " + current.title)
                    .font(.subheadline.weight(.medium))
                ProgressView(value: Double(current.rawValue + (current == .complete ? 1 : 0)), total: 5)
                    .accessibilityLabel("配对步骤")
                    .accessibilityValue(current.title)
                DisclosureGroup("查看完整步骤") {
                    ForEach(NinebotPairingPresentation.Step.allCases, id: \.rawValue) { step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: stepSymbol(step, current: current)).accessibilityHidden(true)
                            Text(step.title)
                            Spacer(minLength: 8)
                            if step == .confirm, current.rawValue > step.rawValue,
                               !connection.hasPairingAcknowledgement {
                                Text("沿用已存配对").font(.caption).foregroundStyle(.secondary)
                            } else if step == current { Text("当前").font(.caption).foregroundStyle(.secondary) }
                        }
                        .font(.subheadline)
                        .foregroundStyle(step.rawValue > current.rawValue ? Color.secondary : Color.primary)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    @ViewBuilder private var successSection: some View {
        if !locked, connection.phase == .paired, let vehicle = connection.pairedVehicle {
            Section {
                Label(vehicle.title, systemImage: "checkmark.shield.fill")
                if connection.garage.selected?.id == vehicle.id {
                    Text("这台车已用于当前车辆配置。")
                } else {
                    Button("用于当前车辆") { connection.selectVehicle(vehicle.id) }
                        .disabled(!connection.canChooseVehicle)
                }
                if !connection.canChooseVehicle {
                    Text("正在结束配对连接，请稍候…").font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("认证成功")
            } footer: { Text("已保存本机身份；配对成功不代表仪表已出画。返回首页启动 CarPlay 后再确认投屏。") }
        }
    }

    @ViewBuilder private func pairingControls(now: TimeInterval) -> some View {
        if !locked {
            Section {
                if connection.garage.selected != nil {
                    Button(CWL("一键重新配对（按 P 键）")) { connection.rePairSelectedVehicle() }
                        .disabled(!connection.canQuickRePair)
                    Text("重新配对当前所选车辆，无需删除记录；等车机就绪后再按 P 键。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if connection.canBeginPairing {
                    Button("发送配对请求") {
                        pairingToConfirm = connection.pairingTarget
                        confirmsPairing = pairingToConfirm != nil
                    }
                        .buttonStyle(.borderedProminent)
                    Text("发送请求后先等待「车机已就绪」，再按一下车上的 P 键。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let window = connection.confirmationWindow {
                    let remaining = window.remaining(at: now)
                    Text(remaining > 0 ? "等待 P 键确认 · 还剩 \(remaining) 秒" : "确认窗口已结束，正在处理结果…")
                        .font(.headline).monospacedDigit()
                        .accessibilityLabel("等待 P 键确认，剩余 \(remaining) 秒")
                }
                if connection.canRetryPairing {
                    Button("重试这台车") { connection.retryPairing() }
                    if let name = connection.retryTargetName {
                        Text("重试目标：" + name).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if connection.isPairing {
                    Button(connection.isScanning ? "停止扫描" : "取消配对", role: .cancel) { connection.cancelPairing() }
                } else {
                    Button(connection.devices.isEmpty ? "扫描附近车辆（30 秒）" : "重新扫描（30 秒）") { connection.startScan() }
                        .disabled(!connection.canScan || connection.finder.stage != .idle)
                }
            } header: {
                Text("添加与检查")
            } footer: { Text("给车辆通电并靠近设备。首次配对需按 P 键确认；若其他 App 正占用蓝牙，请先结束其车辆连接后重试。") }

            if connection.canScan {
                Section {
                    if let window = connection.scanWindow {
                        Text("扫描剩余 \(window.remaining(at: now)) 秒 · 九号已识别 \(connection.devices.count) 台")
                            .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if connection.devices.isEmpty {
                        Text(connection.scanReport.packetCount > 0
                            ? "已收到附近蓝牙广播，尚未识别到九号车辆。请展开下方其他蓝牙核对。"
                            : connection.isScanning ? "正在等待九号车辆广播…" : "尚无已识别车辆，点击上方按钮开始扫描。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(connection.devices) { device in
                        nearbyRow(device, now: now)
                    }
                } header: {
                    Text("附近车辆")
                } footer: { Text("仅显示通过九号广播校验的设备。相同名称可按本机识别码区分；信号强弱仅供参考，列表不会自动选车。") }
            }
        }
    }

    @ViewBuilder private func scanDiagnosticsSection(now: TimeInterval) -> some View {
        if !locked, connection.canScan {
            Section {
                Text(connection.scanReport.summary)
                    .font(.footnote).foregroundStyle(.secondary)
                if connection.scanReport.entries.isEmpty {
                    Text("保持 App 在前台扫描。给车辆通电并靠近；结束九号出行及其他设备上的车辆蓝牙连接后重试，车辆被占用时可能不再广播。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if !connection.scanReport.unrecognized.isEmpty {
                    DisclosureGroup(isExpanded: $showsOtherBluetooth) {
                        ForEach(connection.scanReport.unrecognized) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.name).foregroundStyle(.primary)
                                Text("本机识别码 \(item.shortID) · \(NinebotPairingWindow.signal(item.rssi))")
                                if item.systemConnected {
                                    Text("扫描开始时系统已有连接，可能由其他 App 使用。请先结束官方车辆连接后重新扫描。")
                                } else {
                                    Text(NinebotPairingWindow.isFresh(lastSeen: item.lastSeen, now: now)
                                         ? item.reason : "本轮曾收到，当前广播已过期。")
                                }
                                if item.hasUART { Text("包含通用指令服务提示，仍未确认车型和配对协议。") }
                            }
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .accessibilityElement(children: .combine)
                        }
                    } label: {
                        Text("附近其他蓝牙（未确认）· \(connection.scanReport.unrecognized.count) 台")
                    }
                }
                Button(copiedScanDiagnostics ? "再次复制扫描诊断" : "复制扫描诊断") {
                    UIPasteboard.general.string = connection.scanDiagnosticsJSON
                    copiedScanDiagnostics = true
                }
                if copiedScanDiagnostics { Text("已复制，可粘贴给开发者排查。新一轮扫描后请重新复制。")
                    .font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text("找不到车辆？")
            } footer: {
                Text("其他蓝牙仅供核对，不会自动连接或发送配对请求。诊断包含本轮设备名称、本机识别码及广播格式摘要，不包含完整广播载荷或配对密钥。本机识别码不是蓝牙 MAC。最多记录 100 台。")
            }
        }
    }

    @ViewBuilder private var finderSection: some View {
        if !locked, connection.canScan {
            Section {
                switch connection.finder.stage {
                case .idle:
                    Button("帮我找自己的车") { connection.beginFindingVehicle() }
                    Text("先核对九号出行中的蓝牙名称；仍分不清时，用断电与通电两轮扫描找候选设备。")
                        .font(.footnote).foregroundStyle(.secondary)
                case .prepareOff:
                    Text("1 · 先给自己的车辆断电")
                    Text("车辆静止后操作，等附近广播稳定，再开始第一轮扫描。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("已断电，开始第一轮扫描") { connection.scanFinderRound() }
                case .scanningOff:
                    Text("1 · 正在记录断电时的附近设备")
                    Text("请保持自己的车辆断电，等待这一轮 30 秒扫描结束。")
                        .font(.footnote).foregroundStyle(.secondary)
                case .prepareOn:
                    Text("2 · 给自己的车辆通电")
                    Text("第一轮已完成。保持位置不变，等车辆启动后再扫描。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("已通电，开始第二轮扫描") { connection.scanFinderRound() }
                case .scanningOn:
                    Text("2 · 正在记录通电后的附近设备")
                    Text("请保持车辆通电，等待这一轮扫描结束。")
                        .font(.footnote).foregroundStyle(.secondary)
                case .results:
                    Text(connection.finder.suggestions.isEmpty ? "没有找到明显新增的候选设备" : "发现 \(connection.finder.suggestions.count) 个新增候选，请在下方核对")
                    Text("有些车断电后仍广播；其他车辆靠近也会新增。请对照名称和信号，选中后继续 P 键确认与身份认证。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("重新做两轮对比") { connection.beginFindingVehicle() }
                }
                if connection.finder.stage != .idle {
                    Button("结束找车引导", role: .cancel) { connection.cancelFindingVehicle() }
                }
            } header: {
                Text("确认自己的车辆")
            } footer: {
                Text("找车结果只用于辅助核对，不自动连接或证明车辆归属。")
            }
        }
    }

    private var savedVehiclesSection: some View {
        Section {
            vehicleRow("不启用车辆蓝牙自动连接", detail: "保留已有配对，启动时不自动连接车辆蓝牙。",
                       selected: connection.garage.selected == nil) { connection.selectVehicle(nil) }
            ForEach(connection.garage.vehicles) { vehicle in
                VStack(alignment: .leading, spacing: 8) {
                    vehicleRow(vehicle.title, detail: "蓝牙名称 " + vehicle.name + " · 本机识别码 " + String(vehicle.id.uuidString.suffix(6)),
                               selected: vehicle.id == connection.garage.selected?.id) { connection.selectVehicle(vehicle.id) }
                    if !locked {
                        Button { connection.checkPairedVehicle(vehicle.id) } label: {
                            Label("检查蓝牙连接", systemImage: "arrow.clockwise")
                                .font(.subheadline).frame(minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        Button("修改显示名称") {
                            vehicleToRename = vehicle; editedName = vehicle.displayName ?? ""; showsRename = true
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                    }
                }
                .swipeActions(allowsFullSwipe: false) {
                    Button("删除", role: .destructive) {
                        vehicleToForget = vehicle; confirmsRemoval = true
                    }
                }
            }
        } header: {
            Text("已配对车辆")
        } footer: {
            Text("选择的车辆跟随当前车辆配置保存。「检查蓝牙连接」只验证已存身份，不开启仪表导航；需要重新配对时仍由你发送请求并按 P 键确认。")
        }
        .disabled(locked || !connection.canChooseVehicle)
    }

    private func nearbyRow(_ device: NinebotVehicleConnection.Device, now: TimeInterval) -> some View {
        let fresh = connection.isFresh(device, at: now)
        return Button {
            deviceToConfirm = device; confirmsConnection = true
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(connection.garage.vehicles.first(where: { $0.id == device.id })?.title ?? device.name).foregroundStyle(.primary)
                if connection.finder.suggestions.contains(device.id) {
                    Label("通电后新发现 · 建议核对", systemImage: "magnifyingglass")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("本机识别码 \(device.shortID) · \(NinebotPairingWindow.signal(device.rssi))")
                    .font(.footnote).foregroundStyle(.secondary)
                Text(fresh ? device.detail : "广播已过期，请重新扫描。")
                    .font(.footnote).foregroundStyle(.secondary)
                Text(connection.garage.vehicles.contains(where: { $0.id == device.id })
                     ? "已在本机配对 · 连接后验证身份" : "尚未验证车辆身份")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .disabled(!connection.canConnect(device, at: now))
    }

    private var stateSymbol: String {
        if connection.phase == .failed || connection.phase == .unavailable { return "exclamationmark.circle" }
        if connection.phase == .paired { return "checkmark.shield.fill" }
        if connection.readyForButtonPress { return "hand.tap.fill" }
        return "scooter"
    }

    private var stateColor: Color {
        if connection.phase == .failed || connection.phase == .unavailable { return .orange }
        if connection.phase == .paired || connection.readyForButtonPress { return .green }
        return .primary
    }

    private func stepSymbol(_ step: NinebotPairingPresentation.Step, current: NinebotPairingPresentation.Step) -> String {
        if step == .confirm, current.rawValue > step.rawValue, !connection.hasPairingAcknowledgement { return "arrow.right.circle" }
        return step.rawValue < current.rawValue || current == .complete ? "checkmark.circle.fill"
            : step == current ? "circle.inset.filled" : "circle"
    }

    private func vehicleRow(_ title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct NinebotVehicleDiagnosticsLogView: View {
    @ObservedObject var connection: NinebotVehicleConnection
    @State private var copiedLogs = false

    var body: some View {
        Form {
            Section {
                Toggle(CWL("记录每个蓝牙数据帧"), isOn: $connection.logsBluetoothFrames)
            } footer: {
                Text(CWL("连接状态和错误始终会记录。排查蓝牙问题时可开启逐帧日志。"))
            }

            Section {
                if connection.debugLogs.isEmpty {
                    Text(CWL("暂无九号蓝牙日志。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text(connection.debugLogs.joined(separator: "\n"))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text(CWL("九号蓝牙诊断日志"))
            } footer: {
                Text(CWL("最近 80 条，不含蓝牙配对密钥或敏感载荷。同时也会写入「诊断与实验 › 日志」。"))
            }

            if !connection.debugLogs.isEmpty {
                Section {
                    Button {
                        UIPasteboard.general.string = connection.debugLogs.joined(separator: "\n")
                        copiedLogs = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedLogs = false }
                    } label: {
                        HStack(spacing: 14) {
                            SettingsIconBadge(symbol: copiedLogs ? "checkmark" : "doc.on.doc.fill",
                                              color: copiedLogs ? .systemGreen : .systemBlue)
                            Text(copiedLogs ? CWL("已复制蓝牙日志") : CWL("复制蓝牙日志"))
                                .font(.body)
                                .foregroundStyle(.primary)
                            Spacer(minLength: 4)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }

                    Button(role: .destructive) {
                        connection.clearDebugLogs()
                    } label: {
                        HStack(spacing: 14) {
                            SettingsIconBadge(symbol: "trash.fill", color: .systemRed)
                            Text(CWL("清空蓝牙日志"))
                                .font(.body)
                                .foregroundStyle(.red)
                            Spacer(minLength: 4)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                }
            }
        }
        .navigationTitle(CWL("九号蓝牙日志"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Rounded, colored icon tile matching `SettingsIcon` in `SettingsUI.swift`.
private struct SettingsIconBadge: View {
    let symbol: String
    let color: UIColor
    var size: CGFloat = 29
    var cornerRadius: CGFloat = 7
    var symbolSize: CGFloat = 14

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(uiColor: color))
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
