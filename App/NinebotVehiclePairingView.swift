import SwiftUI
import UIKit

struct NinebotVehiclePairingView: View {
    @ObservedObject var connection: NinebotVehicleConnection
    let locked: Bool
    @State private var deviceToConnect: NinebotVehicleConnection.Device?
    @State private var confirmsConnection = false
    @State private var vehicleToForget: NinebotVehicle?
    @State private var confirmsRemoval = false

    var body: some View {
        Form {
            Section("连接状态") {
                Label(connection.status,
                      systemImage: connection.phase == .failed || connection.phase == .unavailable
                        ? "exclamationmark.circle" : "scooter")
                if connection.readyForButtonPress {
                    Label("车机已就绪，请短按车辆 P 键", systemImage: "hand.tap.fill")
                        .foregroundStyle(.green)
                }
                if connection.isScanning { ProgressView("正在扫描九号车辆…") }
            }

            Section("车把媒体按键（实验）") {
                Toggle("接收九号车把按键", isOn: Binding(
                    get: { connection.handlebarMediaKeysEnabled },
                    set: { connection.setHandlebarMediaKeysEnabled($0) }
                ))
                .disabled(locked)
                Text("启用后会向已配对车辆发送播放状态和曲目信息以激活按键上报。播放/暂停、切歌和音量键会发送到 CarPlay；仅适用于已验证的车型和固件。")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            if !locked {
                Section("附近车辆") {
                    Button(connection.isScanning ? "停止扫描" : "扫描附近车辆") {
                        connection.isScanning ? connection.stopScan() : connection.startScan()
                    }
                    .disabled(!connection.isScanning && !connection.canScan)
                    ForEach(connection.devices) { device in
                        Button {
                            deviceToConnect = device
                            confirmsConnection = true
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(device.name).foregroundStyle(.primary)
                                Text(device.detail).font(.footnote).foregroundStyle(.secondary)
                                Text("本机识别码 \(device.id.uuidString.suffix(6))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(!connection.canScan || !device.isConnectable)
                    }
                    if connection.canBeginPairing {
                        Button("建立本机配对并按 P 键确认") { connection.beginPairing() }
                            .buttonStyle(.borderedProminent)
                    }
                    if connection.isPairing {
                        Button("取消配对", role: .cancel) { connection.cancelPairing() }
                    }
                }

                Section("已配对车辆") {
                    Button("不启用车辆蓝牙自动连接") { connection.selectVehicle(nil) }
                        .disabled(!connection.canChooseVehicle)
                    ForEach(connection.garage.vehicles) { vehicle in
                        HStack {
                            Button {
                                connection.selectVehicle(vehicle.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(vehicle.title).foregroundStyle(.primary)
                                    Text(vehicle.name).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if connection.garage.selected?.id == vehicle.id {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                            Button(role: .destructive) {
                                vehicleToForget = vehicle
                                confirmsRemoval = true
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    if connection.garage.selected != nil {
                        Button("一键重新配对（按 P 键）") { connection.rePairSelectedVehicle() }
                            .disabled(!connection.canQuickRePair)
                    }
                    if connection.canClearStaleKey {
                        Button("清除未完成配对密钥", role: .destructive) { connection.clearStaleKey() }
                    }
                }
            }

            Section("九号蓝牙诊断日志") {
                if connection.debugLogs.isEmpty {
                    Text("暂无日志").foregroundStyle(.secondary)
                } else {
                    Text(connection.debugLogs.joined(separator: "\n"))
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
                if !connection.debugLogs.isEmpty {
                    Button("复制日志") { UIPasteboard.general.string = connection.debugLogs.joined(separator: "\n") }
                    Button("清除日志", role: .destructive) { connection.clearDebugLogs() }
                }
            }
        }
        .confirmationDialog("核对连接目标", isPresented: $confirmsConnection,
                            presenting: deviceToConnect) { device in
            Button("确认并连接") { if !locked { connection.connectForPairing(device) } }
            Button("取消", role: .cancel) {}
        } message: { device in
            Text("蓝牙名称：\(device.name)\n本机识别码：\(device.id.uuidString.suffix(6))\n请确认这是你自己的车辆。")
        }
        .confirmationDialog("删除本机配对记录？", isPresented: $confirmsRemoval,
                            presenting: vehicleToForget) { vehicle in
            Button("删除 \(vehicle.title)", role: .destructive) { connection.forgetVehicle(vehicle.id) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("仅删除本机车辆记录和蓝牙密钥，不影响车辆官方账号绑定。")
        }
        .onDisappear { if !locked { connection.cancelPairing() } }
    }
}

struct NinebotVehicleDiagnosticsLogView: View {
    @ObservedObject var connection: NinebotVehicleConnection

    var body: some View {
        Form {
            Section("九号蓝牙诊断日志") {
                if connection.debugLogs.isEmpty {
                    Text("暂无九号蓝牙日志。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(connection.debugLogs.joined(separator: "\n"))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button("复制日志") { UIPasteboard.general.string = connection.debugLogs.joined(separator: "\n") }
                    Button("清除日志", role: .destructive) { connection.clearDebugLogs() }
                }
            }
        }
    }
}
