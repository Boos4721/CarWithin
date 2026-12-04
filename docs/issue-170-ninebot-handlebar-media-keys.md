# Issue #170：九号车把媒体键控制 CarPlay

核对日期：2026-12-04。已加入默认关闭的实验性 BLE 按键接入；尚未完成九号车型实车适配。

## 仓库现状

- `App/CarPlayControls.swift` 已定义 `.previous`、`.playPause`、`.next`，以及旋钮方向 `.knobPrevious` / `.knobNext` 与 `.select`。
- `App/NativeReceiver.swift` 的 `press(_:)` 已将上述控制转成 CarPlay HID 输入报告。因此收到车把事件后可以复用现有控制入口，无需另造 CarPlay 按键协议。
- `App/NinebotVehicleConnection.swift` 原有连接九号 NUS（`6E400001`）、通知、会话加密和 `VehicleBLEFrame` 收发；当前改动在此基础上加入 `cmd=0x90` 媒体帧处理。
- 该 BLE 客户端拥有配对密钥及单一协议状态机。媒体帧集成前须确认 NAV 与媒体命令的序号、加密计数器、认证状态及并发写入如何共享，不能并行创建第二个加密器或绕过现有发送队列。
- 当前源码已在 `NinebotVehicleConnection` 的原有认证连接和加密写队列中实现可选的媒体状态/元数据发送、按键帧 ACK 及 `CarPlayControl` 转发。车辆设置中的“接收九号车把按键”默认关闭；切换配置会持久保存。
- 当前版本按 Issue 描述每秒发送一次占位曲目信息以维持媒体会话。五种媒体键均转成 CarPlay HID：播放/暂停、上一曲、下一曲及 Consumer Control 音量增减。

## Issue 给出的按键映射

Issue #170 提供的明文层事件定义如下，收到匹配帧后还要求回应 ACK：

| 事件码 | 建议 CarWithin 控制 |
| --- | --- |
| `0x01` 播放/暂停 | `.playPause` |
| `0x02` 上一曲 | `.previous` |
| `0x03` 下一曲 | `.next` |
| `0x04` 音量增加 | CarPlay Consumer Control 音量增加 |
| `0x05` 音量降低 | CarPlay Consumer Control 音量降低 |

Issue 所述的“焦点移动/确认”可对应已有 `.knobPrevious` / `.knobNext` / `.select`，但应由用户选择映射。默认媒体映射应保持可预测，不能把音量键隐式映射成焦点移动。

## 通道判断

1. **AVRCP**：Issue 建议让 iPhone 接收标准 AVRCP 控制。Apple 公开的 MediaPlayer API 提供系统向当前 Now Playing 应用派发远程媒体命令的 `MPRemoteCommandCenter`，但这不是让普通 iOS 应用自行注册为通用 AVRCP Target 的 API。CarWithin 当前也没有 MediaPlayer 远程命令转 HID 的路径。需要用目标 iOS 版本和实际九号仪表验证配对后系统是否把车把事件送达 CarWithin；不能只凭“标准 AVRCP”推断可用。
2. **九号 BLE 媒体透传**：Issue 给出 NUS、`cmd=0x90`、会话激活、元数据刷新与 ACK 的说明。现已在已认证 BLE 会话中实现可选媒体通道，但不同车型可能需要 V3 离线密钥；须确认具体型号、固件、协议版本和用户已授权的车辆密钥，兼容性尚待实车验证。

Apple 文档说明 `MPRemoteCommandCenter` 用于接收当前 Now Playing 场景的附件/系统远程媒体事件，应用需满足 Now Playing 条件：[MPRemoteCommand](https://developer.apple.com/documentation/mediaplayer/mpremotecommand)、[Handling external player events](https://developer.apple.com/documentation/mediaplayer/handling-external-player-events-notifications)。这支持“系统可能派发媒体事件”的判断，不证明九号仪表的 AVRCP 行为，也不提供通用 AVRCP Target 注册接口。

## 后续验证

1. 在授权车辆上记录车型/固件、iOS 版本和协议版本，确认开关开启后会话激活、每秒元数据刷新、按键到达及 ACK 时序。
2. 核对帧长度、方向、目标节点、V3 加密计数及连续按键行为；确认播放/暂停、上一曲、下一曲对 CarPlay HID 的实际效果。
3. 检查停止投屏、断连和重连时车辆是否正常退出媒体态；停止投屏时实现会发送 EXIT 并停止刷新，断连情形仍需实车确认。
4. Issue 中的协议说明是实现依据线索，尚不能代替本仓库的协议验证；开关应在已确认兼容的车型上启用。

## PR #168 状态核对

本地 `HEAD=416dfb0` 是合并提交，第二父提交为 `ce27e16`；PR #168 的提交 `fea7a65` 已在当前历史中，BMS 修复的后续修正 `ce27e16` 也在历史中。PR 页面本次读取仍显示 Open，因此“修复已进入此工作分支”和“GitHub PR 已合并”是两个不同状态。此轮没有对 GitHub PR 做评论、关闭或合并操作。
