# 控制器实时数据接入调研

核对日期：2026-11-27。目标为 APT、甲胄、远驱、凌博的只读实时信息，叠加到现有 CarPlay 仪表画面。本文件是调研与接入规格，不代表已经实现或完成实车适配。

## NinebotDash 的参考范围

- 仓库：[zyfzsi/NinebotDash](https://github.com/zyfzsi/NinebotDash)，核对版本 `cd8e25a9a0c657b05b4109068a14355dbfe2f1ca`。
- 当前 Git 树只有 README、LICENSE 和图片；README 明确说明不包含源代码，安装包通过 Releases 发布。
- 说明中的车辆蓝牙遥测为九号整车的车速、功率、动能回收、电量及续航，需要用户自行提供本车离线凭证。不能据此判断能直接读取所有第三方控制器的母线电流、相电流或温度。
- [NinebotDashX](https://github.com/midi89888i/NinebotDashX) 是另一个仓库，公开了 ANT BMS、九号配对与投屏等代码；当前没有找到 APT、甲胄、远驱、凌博四类控制器解析模块。其 README 也注明部分协议移植自 CarWithin。

## 找到的四品牌协议线索

[wintsa123/esp32BMSGPS](https://github.com/wintsa123/esp32BMSGPS) 在版本 `e5012289d42dd57b51cb079dbf55e6bc95524c26` 中包含四品牌的五个候选协议模块。

| 品牌 | 候选适配范围 | 连接线索 | 关键限制 |
| --- | --- | --- | --- |
| APT | A8、安培旧版分别适配 | 参考实现走 GATT 全服务发现，没有固定 UUID | 新旧帧结构、校验及温度换算不同，不能用一个解析器覆盖；旧版无帧校验，部分字段实验性 |
| 甲胄 | DS11 / DS15 桥接协议 | 发现节点、设备信息、DCF 元数据、Monitor 读取 | 参考实现未按 DCF 完整解释缩放，假设比例为 1，量纲仍待核对；其他甲胄系列不能据此宣称支持 |
| 远驱 | FarDriver 候选协议 | 参考注册表为 FFE0 服务、FFEC 通知及写入 | 需要确认新旧帧、固件和模块；另一条 YuanQu FOC 在参考项目中为独立协议，本期不能自动混用 |
| 凌博 | Lingbo 候选协议 | 参考注册表为 FFF0 服务、FFF1 通知、FFF2 写入 | 先读标定系数，之后才换算母线电压及电流；缺失或无效标定时不能用默认倍率显示 |

源码索引：

- [协议注册表](https://github.com/wintsa123/esp32BMSGPS/blob/e5012289d42dd57b51cb079dbf55e6bc95524c26/components/esp_bms_controller_protocol/esp_bms_controller_protocol.c)
- [协议基线与证据范围](https://github.com/wintsa123/esp32BMSGPS/blob/e5012289d42dd57b51cb079dbf55e6bc95524c26/docs/protocols/motexa-baseline.md)
- [交叉核对报告](https://github.com/wintsa123/esp32BMSGPS/blob/e5012289d42dd57b51cb079dbf55e6bc95524c26/docs/protocols/cross-verification.md)

该项目 README 标注控制器尚待实测；协议基线来自 Motexa 2.7.0 的静态分析，尚未完成实车 HCI 抓包验证。代码自测不能证明具体车辆的字段、倍率及握手已经可用。

该版本采用 PolyForm Noncommercial 1.0.0，并非 MIT。当前仅在仓库外读取资料，没有把它的源码、测试或实现拷入 CarWithin；后续代码复用需要匹配项目分发方式和实际授权，不能把其实现重新标成 MIT。

远驱还可交叉核对以下独立资料：

- [jackhumbert/fardriver-controllers](https://github.com/jackhumbert/fardriver-controllers)：串口帧与校验等协议资料。
- [theabstractpyro/fardriver-reverse-engineering](https://github.com/theabstractpyro/fardriver-reverse-engineering)：BLE 帧结构、字段、校验与采样研究。
- [theabstractpyro/fardriver-dashboard](https://github.com/theabstractpyro/fardriver-dashboard)：作者报告用真实通信记录回放验证电压、电流、功率、转速、温度等；新版协议等部分仍未验证。其结果不自动构成 CarWithin 的实车验证。

## 显示字段的约束

首批目标为母线电压、母线电流、控制器温度、电机温度；转速及故障信息按已确认协议提供。相电流需要保留协议定义及测量形式；相电压需要额外证据。

- 参考协议公共遥测结构没有输出相电流或相电压。APT A8 源码虽存在峰值相电流偏移，凌博存在相电流平方值与标定常量，甲胄请求表包含相电流地址，但这些都不足以直接认定端到端数值已经可用。
- 不把相电流峰值、有效值、dq 电流或限流配置互相替代，也不把 Vd/Vq 标成 U/V/W 相电压。
- 母线电压与 BMS 总压分别存储，母线电流与 BMS 电流分别标记来源。来源不同的值不能拼接成一个未经注明的功率读数。
- 缺失字段为可选值；真实零保留，未提供或未确认时显示 `--`。每个字段记录自身接收时间，辅助帧不能延长旧实时值的有效期。
- 未知协议、无效校验、未完成标定或缺失 DCF 量纲时，不展示推测的工程数值。

## 在 CarWithin 中的接入规格

1. 建立独立控制器客户端及统一数据模型，协议解析与 CoreBluetooth 分离；与现有 BMS 客户端独立连接、重连和判定失联。
2. 设备扫描只形成候选；用户明确选择设备及协议版本，收到有效应答并核对读数后保存。通用 FFE0/FFF0 服务、广播名和信号强弱都不能单独确认品牌或车辆归属。
3. 只发送已明确为会话准备、订阅或读取用途的命令，分别审查启动帧与心跳的实际含义。
4. 车辆预设关联各自的 BMS 和控制器。手机详情页显示来源、协议版本、字段支持情况与更新时间。
5. 复用现有仪表叠加通道；先规划电池与控制器共享卡片，避免两个独立卡片重叠。4.3 寸精选四项，其他尺寸可配置。
6. 本次记录保留各来源时间戳、采样覆盖率和断连区间；已停止记录不受之后重连影响。
7. 验证覆盖分包、粘包、噪声、长度上限、校验、标定缺失、量纲、负电流、真实零和失联，再做真机 BLE、与 BMS 并行、仪表实际输出验证。使用真机 arm64 构建，不增加模拟器步骤。

目前已找到可继续研究的五条协议路径，尚未修改 App 或声明任何控制器已适配。具体型号、配套 App／小程序版本和实车对照读数仍是确认支持范围所需的证据。
