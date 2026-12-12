import UIKit

/// Status and shortcuts for the generic five-inch instrument firmware profile.
/// Receiving video on the phone does not prove the instrument displayed it.
final class FirmwareCompanionView: UIView {
    var onConnect: (() -> Void)?
    var onWiFi: (() -> Void)?
    var onPair: (() -> Void)?
    var onAutomation: (() -> Void)?
    var onBMS: (() -> Void)?

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let networkLabel = UILabel()
    private let connectionLabel = UILabel()
    private let vehicleLabel = UILabel()
    private let bmsStatusLabel = UILabel()
    private let bmsValuesLabel = UILabel()
    private let connectButton = UIButton(type: .system)
    private let wifiButton = FirmwareCompanionView.actionButton(CWL("仪表 Wi-Fi"), icon: "wifi")
    private let pairButton = FirmwareCompanionView.actionButton(CWL("车辆配对"), icon: "scooter")
    private let automationButton = FirmwareCompanionView.actionButton(CWL("快捷指令"), icon: "bolt.circle")
    private let bmsButton = FirmwareCompanionView.actionButton(CWL("蚂蚁 BMS"), icon: "battery.100")

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 24
        layer.cornerCurve = .continuous
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 20, leading: 20, bottom: 20, trailing: 20)
        titleLabel.text = CWL("E80CMK2 固件配套")
        titleLabel.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .title2).pointSize, weight: .bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.text = CWL("五寸仪表通用 · CarPlay · 蚂蚁 BMS")
        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.adjustsFontForContentSizeCategory = true
        for label in [networkLabel, connectionLabel, vehicleLabel, bmsStatusLabel, bmsValuesLabel] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        networkLabel.font = .preferredFont(forTextStyle: .body)
        connectionLabel.font = .preferredFont(forTextStyle: .subheadline)
        connectionLabel.textColor = .secondaryLabel
        vehicleLabel.font = .preferredFont(forTextStyle: .subheadline)
        vehicleLabel.textColor = .secondaryLabel
        bmsStatusLabel.font = .preferredFont(forTextStyle: .headline)
        bmsValuesLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        bmsValuesLabel.textColor = .secondaryLabel
        connectButton.configuration = .filled()
        connectButton.configuration?.cornerStyle = .large
        connectButton.configuration?.image = UIImage(systemName: "play.fill")
        connectButton.configuration?.imagePadding = 8
        connectButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20)
        connectButton.addAction(UIAction { [weak self] _ in self?.onConnect?() }, for: .touchUpInside)
        wifiButton.addTarget(self, action: #selector(openWiFi), for: .touchUpInside)
        pairButton.addTarget(self, action: #selector(openPairing), for: .touchUpInside)
        automationButton.addTarget(self, action: #selector(openAutomation), for: .touchUpInside)
        bmsButton.addTarget(self, action: #selector(openBMS), for: .touchUpInside)

        let firstRow = UIStackView(arrangedSubviews: [wifiButton, pairButton])
        let secondRow = UIStackView(arrangedSubviews: [automationButton, bmsButton])
        [firstRow, secondRow].forEach { $0.axis = .horizontal; $0.spacing = 8; $0.distribution = .fillEqually }
        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, networkLabel, connectionLabel,
                                                  vehicleLabel, bmsStatusLabel, bmsValuesLabel, connectButton,
                                                  firstRow, secondRow])
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(2, after: titleLabel)
        stack.setCustomSpacing(14, after: subtitleLabel)
        stack.setCustomSpacing(2, after: networkLabel)
        stack.setCustomSpacing(8, after: vehicleLabel)
        stack.setCustomSpacing(2, after: bmsStatusLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor),
            firstRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            secondRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(selectedSSID: String, currentSSID: String?, currentAddress: String?, networkMatches: Bool,
                phase: InstrumentAutoConnectCoordinator.Phase, failureCount: Int,
                automaticStartEnabled: Bool, connectionRequested: Bool, isRunning: Bool,
                identityReady: Bool, vehicleName: String?, bmsReading: ANTBMSReading?, bmsEnabled: Bool) {
        if networkMatches, let currentSSID {
            networkLabel.text = CWL("仪表 Wi-Fi：已连接 · {1}", [String(describing: currentSSID)])
            if let currentAddress { networkLabel.text? += "  ·  " + currentAddress }
            networkLabel.textColor = .systemGreen
        } else if selectedSSID.isEmpty {
            networkLabel.text = CWL("仪表 Wi-Fi：请先添加并选择 Wi-Fi 预设")
            networkLabel.textColor = .systemOrange
        } else if let currentSSID {
            networkLabel.text = CWL("当前 Wi-Fi：{1} · 目标：{2}", [String(describing: currentSSID), String(describing: selectedSSID)])
            networkLabel.textColor = .systemOrange
        } else {
            networkLabel.text = CWL("仪表 Wi-Fi：未确认当前网络，请检查 Wi-Fi 与定位权限")
            networkLabel.textColor = .systemOrange
        }
        switch phase {
        case .waiting:
            connectionLabel.text = connectionRequested
                ? CWL("等待仪表 Wi-Fi 与 CarPlay 应答…")
                : automaticStartEnabled
                ? CWL("前台等待仪表应答 · 可用快捷指令打开 CarWithin")
                : CWL("已就绪 · 点按下方按钮连接仪表")
        case .probing: connectionLabel.text = CWL("正在确认仪表的 CarPlay 服务…")
        case .starting: connectionLabel.text = CWL("正在启动 iPhone CarPlay…")
        case .streaming: connectionLabel.text = CWL("iPhone 已收到 CarPlay 视频 · 仪表全屏需实车确认")
        case .retrying:
            connectionLabel.text = failureCount > 0
                ? CWL("启动未完成 · 正在等待第 {1} 次重试", [String(describing: failureCount + 1)])
                : CWL("启动未完成 · 正在重试")
        case .paused:
            connectionLabel.text = failureCount >= 3
                ? CWL("连续启动失败 3 次 · 点按按钮后重试")
                : CWL("自动连接已暂停 · 点按按钮重新连接")
        }
        connectionLabel.textColor = phase == .streaming ? .systemGreen : .secondaryLabel
        vehicleLabel.text = vehicleName.map { CWL("九号车辆配对：{1}", [String(describing: $0)]) }
            ?? CWL("九号车辆配对：尚未选择车辆（可选）")
        if !bmsEnabled {
            bmsStatusLabel.text = CWL("蚂蚁 BMS：尚未启用")
            bmsValuesLabel.text = CWL("电量 --   电压 --   电流 --   功率 --")
        } else if let bmsReading {
            bmsStatusLabel.text = CWL("蚂蚁 BMS：实时数据")
            bmsStatusLabel.textColor = .systemGreen
            let fields: [ANTBMSCardConfiguration.Field] = [.charge, .voltage, .current, .power]
            bmsValuesLabel.text = fields.map { field in
                let metric = field.displayMetric(bmsReading)
                return "\(field.title) \(metric.value)\(metric.unit)"
            }.joined(separator: "   ")
        } else {
            bmsStatusLabel.text = CWL("蚂蚁 BMS：等待实时数据")
            bmsStatusLabel.textColor = .secondaryLabel
            bmsValuesLabel.text = CWL("电量 --   电压 --   电流 --   功率 --")
        }
        if !bmsEnabled { bmsStatusLabel.textColor = .secondaryLabel }
        let pending = connectionRequested || phase == .probing || phase == .starting || phase == .retrying
        connectButton.configuration?.title = isRunning ? CWL("停止 CarPlay") : pending && phase != .paused
            ? CWL("取消连接") : CWL("连接仪表并启动 CarPlay")
        connectButton.configuration?.image = UIImage(systemName: isRunning ? "stop.fill" : pending && phase != .paused ? "xmark" : "play.fill")
        connectButton.isEnabled = identityReady || isRunning
        connectButton.accessibilityHint = identityReady ? nil : CWL("请先配置 CarPlay 身份")
    }

    @objc private func openWiFi() { onWiFi?() }
    @objc private func openPairing() { onPair?() }
    @objc private func openAutomation() { onAutomation?() }
    @objc private func openBMS() { onBMS?() }

    private static func actionButton(_ title: String, icon: String) -> UIButton {
        var configuration = UIButton.Configuration.tinted()
        configuration.title = title
        configuration.image = UIImage(systemName: icon)
        configuration.imagePlacement = .leading
        configuration.imagePadding = 7
        configuration.cornerStyle = .medium
        let button = UIButton(configuration: configuration)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        return button
    }
}
