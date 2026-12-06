import Foundation

/// Main-queue session for the direct accessory transport.
final class SameDeviceProbe {
    private let transport = DirectAccessoryTransport()
    private var parser = IAP2Parser()
    private var generation = UUID()
    private var active = false
    private var linked = false
    private var authenticated = false
    private var identified = false
    private var sequence: UInt8 = 0x10
    private var acknowledgement: UInt8 = 0
    private var lastPayloadSequence: UInt8?
    private var session: UInt8 = 1
    private var identity: AccessoryIdentity?
    private var configuration: ReceiverConfiguration?
    private var messageBytes = Data()
    private var requested = false
    private var controlConnected = false
    private var wifiBootstrapFallbackAttempts = 0
    private var bonjourReady = false
    private var bonjourAt: TimeInterval?
    private var pendingStart: ReceiverConfiguration?
    private var startDelayScheduled = false
    private var expectsLocalControl = true
    private var wiFiBootstrap: CarPlayWiFiBootstrap?
    private var startupDeadline: CarPlayStartupDeadline?
    private var startupTimer: DispatchSourceTimer?
    private var lastStage = ""
    var onLog: ((String) -> Void)?
    var onFinished: ((String) -> Void)?
    var onStage: ((String) -> Void)?

    func start(configuration: ReceiverConfiguration, identity: AccessoryIdentity, expectsLocalControl: Bool = true) {
        stop(); active = true; self.identity = identity; self.configuration = configuration
        self.expectsLocalControl = expectsLocalControl
        wifiBootstrapFallbackAttempts = 0
        bonjourReady = false; bonjourAt = nil; pendingStart = nil; startDelayScheduled = false
        let run = generation
        transport.onData = { [weak self] data in self?.receive(data) }
        do {
            if let bootstrap = configuration.wiFiBootstrap {
                wiFiBootstrap = bootstrap
            } else {
                wiFiBootstrap = CarPlayWiFiBootstrap(credentials: try AccessoryMessages.WiFi(
                    ssid: configuration.ssid, password: configuration.password, channel: configuration.wifiChannel))
            }
            // Use transport type 2 for a Wi-Fi accessory connection.
            try transport.start(withIdentifier: configuration.deviceID, transportType: 2)
            if expectsLocalControl {
                startupDeadline = CarPlayStartupDeadline(startedAt: ProcessInfo.processInfo.systemUptime)
                let timer = DispatchSource.makeTimerSource(queue: .main)
                timer.schedule(deadline: .now() + 1, repeating: .seconds(1))
                timer.setEventHandler { [weak self] in
                    guard let self, self.active, self.generation == run else { return }
                    self.checkStartupDeadline()
                }
                startupTimer = timer
                timer.resume()
            }
            if wiFiBootstrap?.usesCurrentNetwork == false {
                onLog?("使用已配置的 Wi-Fi 凭据启动 CarPlay（兼容信道 \(configuration.wifiChannel)）")
            }
            stage("已创建本机配件端点（传输类型 2），正在建立 iAP2")
            try transport.send(IAP2Packet.presence)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, self.active, self.generation == run else { return }
                do {
                    let syn = IAP2Packet(control: 0x80, sequence: self.sequence, acknowledgement: 0, session: 0,
                        payload: Data([1, 5, 8, 0, 7, 0xd0, 0, 0xfa, 3, 3, 1, 0, 1]))
                    try self.transport.send(syn.encoded())
                } catch { self.finish(CWL("本机传输写入失败：{1}", [String(describing: error.localizedDescription)])) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, self.active, self.generation == run, !self.expectsLocalControl, !self.requested else { return }
                self.finish("会话启动超时（链路=\(self.linked)，认证=\(self.authenticated)，识别=\(self.identified)）")
            }
        } catch { finish("本机传输失败：\(error.localizedDescription)") }
    }
    func stop() {
        active = false; generation = UUID(); transport.stop(); transport.onData = nil; parser = IAP2Parser()
        startupTimer?.cancel(); startupTimer = nil; startupDeadline = nil; lastStage = ""
        identity = nil; configuration = nil; messageBytes = Data(); sequence = 0x10; acknowledgement = 0
        wiFiBootstrap = nil
        session = 1; lastPayloadSequence = nil; linked = false; authenticated = false; identified = false; requested = false; controlConnected = false
        wifiBootstrapFallbackAttempts = 0
    }
    func didConnectControl() {
        guard active, !controlConnected else { return }
        controlConnected = true
        startupDeadline?.didReceiveControlRequest(at: ProcessInfo.processInfo.systemUptime)
        stage("CarPlay 控制连接已建立，正在协商会话")
    }
    func bonjourDidRegister() {
        guard active else { return }
        if bonjourAt == nil { bonjourAt = ProcessInfo.processInfo.systemUptime }
        bonjourReady = true
        guard let configuration = pendingStart else { return }
        scheduleStart(configuration, generation: generation)
    }
    func didProgressControl(_ message: String) {
        guard active, startupTimer != nil else { return }
        stage(message)
    }
    func didReceiveVideo() {
        guard active, startupTimer != nil else { return }
        startupDeadline?.didReceiveVideo()
        startupTimer?.cancel(); startupTimer = nil
        onLog?("CarPlay 已收到首帧视频，启动完成")
    }
    private func checkStartupDeadline() {
        guard let failure = startupDeadline?.failure(at: ProcessInfo.processInfo.systemUptime) else { return }
        switch failure {
        case .accessoryHandshake:
            finish("本机配件握手超时（链路=\(linked)，认证=\(authenticated)，识别=\(identified)）。请在设置 → 日志复制记录。")
        case .controlConnection:
            finish("未收到 CarPlay 控制请求。已尝试配置凭据与当前 Wi-Fi 两种启动方式；请检查所选 Wi-Fi，并在设置 → 日志查看连接阶段。")
        case .firstVideo:
            finish("CarPlay 已建立控制连接，但 30 秒内未收到视频。最后阶段：\(lastStage)。请在设置 → 日志复制记录。")
        }
    }
    private func requestSession(_ configuration: ReceiverConfiguration) throws {
        try send(AccessoryMessages.startSession(address: configuration.address, port: configuration.port,
            deviceID: configuration.deviceID, wifi: wiFiBootstrap?.wifi))
    }
    private func scheduleStart(_ configuration: ReceiverConfiguration, generation run: UUID) {
        guard active, generation == run, !controlConnected, !requested else { return }
        guard bonjourReady, let bonjourAt else { return }
        let delay = bonjourAt + 2 - ProcessInfo.processInfo.systemUptime
        guard delay > 0.05 else { beginStart(configuration, generation: run); return }
        guard !startDelayScheduled else { return }
        startDelayScheduled = true
        onLog?(CWL("等待 AirPlay Bonjour 通告稳定后请求 CarPlay"))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.startDelayScheduled = false
            self.beginStart(configuration, generation: run)
        }
    }
    private func beginStart(_ configuration: ReceiverConfiguration, generation run: UUID) {
        guard active, generation == run, !controlConnected, !requested else { return }
        do { try requestSession(configuration) }
        catch { finish(CWL("会话请求失败：{1}", [String(describing: error.localizedDescription)])); return }
        requested = true; pendingStart = nil
        startupDeadline?.didRequestSession()
        stage(CWL("已请求在 {1}:{2} 启动 CarPlay，会话正在等待 TCP 连接", [String(describing: configuration.address), String(describing: configuration.port)]))
        scheduleCurrentNetworkFallback(configuration)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.active, self.generation == run, !self.controlConnected else { return }
            do {
                self.onLog?(CWL("未建立 CarPlay TCP 连接，正在省略 Wi-Fi 参数组重试一次"))
                try self.send(AccessoryMessages.startSession(address: configuration.address, port: configuration.port, deviceID: configuration.deviceID))
            } catch { self.onLog?(CWL("省略 Wi-Fi 参数重试失败：{1}", [String(describing: error)])) }
        }
    }

    private func scheduleCurrentNetworkFallback(_ configuration: ReceiverConfiguration, after delay: TimeInterval = 12) {
        guard let wiFiBootstrap,
              wiFiBootstrap.usesCurrentNetwork || wiFiBootstrap.availableCredentials != nil,
              wifiBootstrapFallbackAttempts < 2 else { return }
        let run = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.active, self.generation == run, !self.controlConnected else { return }
            let wasUsingCurrentNetwork = self.wiFiBootstrap?.usesCurrentNetwork == true
            let switched = wasUsingCurrentNetwork
                ? self.wiFiBootstrap?.useFallbackCredentials() == true
                : self.wiFiBootstrap?.useCurrentNetworkWithoutCredentials() == true
            guard switched else {
                self.finish("CarPlay 未建立控制连接。请确认已连接所选 Wi-Fi，并检查网络名称和密码后重试。")
                return
            }
            self.wifiBootstrapFallbackAttempts += 1
            self.stage(wasUsingCurrentNetwork
                ? "复用当前 Wi-Fi 未建立 CarPlay 连接，正在改用已配置凭据重试"
                : "已配置凭据未建立 CarPlay 连接，正在改为复用当前 Wi-Fi 重试")
            do { try self.requestSession(configuration) }
            catch { self.finish("Wi-Fi 配置回退失败：\(error.localizedDescription)"); return }
            self.scheduleCurrentNetworkFallback(configuration, after: 12)
        }
    }
    private func stage(_ message: String) { lastStage = message; onLog?(message); onStage?(message) }
    private func finish(_ message: String) { onLog?(message); stop(); onFinished?(message) }
    private func ack() throws {
        try transport.send(IAP2Packet(control: 0x40, sequence: sequence, acknowledgement: acknowledgement, session: 0).encoded())
    }
    private func send(_ message: IAP2Message) throws {
        sequence &+= 1
        try transport.send(IAP2Packet(control: 0x40, sequence: sequence, acknowledgement: acknowledgement,
            session: session, payload: message.encoded()).encoded())
        onLog?(String(format: CWL("发送 iAP2 消息 0x%04X"), message.id))
    }
    private func receive(_ data: Data) {
        guard active else { return }
        do {
            for event in try parser.append(data) {
                switch event {
                case .presence: onLog?(CWL("本机 iOS 服务已响应 iAP2 在线探测"))
                case .packet(let packet):
                    acknowledgement = packet.sequence
                    if packet.control & 0x20 != 0 { throw ProtocolError.malformed(CWL("iOS 重置了 iAP2 链路")) }
                    if packet.control & 0x80 != 0 {
                        guard packet.payload.count >= 13 else { throw ProtocolError.malformed(CWL("iAP2 SYN 长度不足")) }
                        session = packet.payload[packet.payload.startIndex + 10]
                        linked = true; try ack(); stage(CWL("本机 iAP2 链路已连接，正在等待配件认证"))
                        continue
                    }
                    guard linked, packet.session == session, !packet.payload.isEmpty else { continue }
                    try ack()
                    if lastPayloadSequence == packet.sequence { continue }
                    lastPayloadSequence = packet.sequence
                    guard messageBytes.count + packet.payload.count <= 65535 else { throw ProtocolError.limitExceeded(CWL("iAP2 控制消息重组")) }
                    messageBytes.append(packet.payload)
                    while messageBytes.count >= 6 {
                        let count = Int(messageBytes[messageBytes.startIndex + 2]) * 256 + Int(messageBytes[messageBytes.startIndex + 3])
                        guard count >= 6 else { throw ProtocolError.malformed(CWL("控制消息长度")) }
                        guard messageBytes.count >= count else { break }
                        let message = try IAP2Message.parse(Data(messageBytes.prefix(count)))
                        messageBytes = Data(messageBytes.dropFirst(count))
                        try handle(message)
                        if !active { return }
                    }
                }
            }
        } catch { finish(CWL("本机配件会话失败：{1}", [String(describing: error.localizedDescription)])) }
    }
    private func handle(_ message: IAP2Message) throws {
        guard let identity, let configuration else { return }
        onLog?(String(format: CWL("收到 iAP2 消息 0x%04X"), message.id))
        switch message.id {
        case 0xaa00:
            try send(IAP2Message(id: 0xaa01, parameters: [IAP2Parameter(id: 0, value: identity.certificateChain)]))
        case 0xaa02:
            guard let challenge = message.parameters.first(where: { $0.id == 0 })?.value else { throw ProtocolError.malformed(CWL("缺少认证挑战")) }
            try send(IAP2Message(id: 0xaa03, parameters: [IAP2Parameter(id: 0, value: identity.sign(challenge: challenge))]))
        case 0xaa04: finish(CWL("iOS 拒绝了配件认证（0xAA04）"))
        case 0xaa05: authenticated = true; stage(CWL("iOS 已接受配件认证"))
        case 0x1d00: try send(AccessoryMessages.identification(name: configuration.name, deviceID: configuration.deviceID))
        case 0x1d02:
            identified = true
            stage(CWL("iOS 已接受配件识别，正在等待 CarPlay 可用通知"))
        case 0x1d03:
            let rejected = message.parameters.map { String(format: "%04X:%@", $0.id, $0.value.prefix(32).map { String(format: "%02X", $0) }.joined()) }.joined(separator: ",")
            finish(CWL("iOS 拒绝了配件识别（0x1D03）：{1}", [String(describing: rejected)]))
        case 0x4300:
            guard authenticated, identified else { throw ProtocolError.malformed(CWL("认证或识别完成前收到 CarPlay 可用通知")) }
            for group in message.parameters {
                let nested = try IAP2Parameter.parse(group.value)
                if let value = nested.first(where: { $0.id == 0 })?.value.first {
                    onLog?(CWL("CarPlay 可用传输 {1}：{2}", [String(describing: group.id), String(describing: value)]))
                }
            }
            if controlConnected || requested { return }
            pendingStart = configuration
            scheduleStart(configuration, generation: generation)
        default: onLog?(String(format: CWL("未处理的配件消息 0x%04X"), message.id))
        }
    }
    private func scheduleLocalSessionRetries(_ configuration: ReceiverConfiguration) {
        let run = generation
        for delay in [3.0, 6.0, 9.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.active, self.generation == run, !self.controlConnected else { return }
                do { try self.requestSession(configuration) }
                catch { self.finish(CWL("会话重试失败：{1}", [String(describing: error.localizedDescription)])) }
            }
        }
    }
}
