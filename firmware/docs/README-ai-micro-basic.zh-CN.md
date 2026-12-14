# AI Micro 基础开发固件

独立可编译的 ESP32-S3 基础工程，版本 **0.1.0-ai-micro-basic**。面向已有 AI Micro 设备的二次开发，包含硬件驱动、USB / 单主机 BLE、Codex 兼容通信及三个示例。

这是独立兼容实现，不是 OpenAI 或 Work Louder 发布的固件。软件验收和实机验收分别记录在 [验证记录](docs/validation.md)；未验证项不表示已经可用。

## 开始使用

1. 安装并激活 **ESP-IDF 5.5.4** 的开发环境，Python 与依赖使用该环境。安装步骤参考 [Espressif 入门文档](https://docs.espressif.com/projects/esp-idf/en/v5.5.4/esp32s3/get-started/index.html)。
2. 将源码 ZIP 解压到短路径目录。无需本项目其他源码，无需私有库和签名密钥。
3. 上电时让摇杆保持回中，手指离开触摸区，以建立初始基准。
4. 在该目录运行：

```text
python tools/build.py --example codex
```

另外两个独立示例：

```text
python tools/build.py --example selftest
python tools/build.py --example keyboard
```

产物分别在 `build-work/<示例>/build`，各示例使用独立 sdkconfig。依赖由 ESP-IDF 组件管理器按 `dependencies.lock` 获取，不需要复制其他固件目录。第一次构建需要联网获取公开依赖。

## 烧录与恢复

1. 通过串口终端以 115200 波特率发送 `STATUS`，记录 `base_mac`，然后关闭终端。
2. 运行 `python tools/enter_download.py --port COM27`。将示例端口替换为实际应用端口；工具会列出新出现的 ROM 端口。
3. 用真实端口和 MAC 执行：

```text
python tools/flash.py --port COM28 --expected-mac AA:BB:CC:DD:EE:FF --build-dir build-work/codex/build --backup-dir device-backups
```

示例包已包含构建产物时，将 `--build-dir` 改为其 `codex`、`selftest` 或 `keyboard` 目录。`flash.py` 先核对芯片 MAC，再备份 16 MB Flash，备份失败即停止。随后只写 bootloader、分区表、OTA 选择数据和 factory 应用并校验，不擦除整片 Flash；不要使用 `erase-flash`。备份可能包含配对信息，留在自己电脑，不要公开。

设备重新枚举后，以 115200 波特率发送 `STATUS`，确认版本为 `0.1.0-ai-micro-basic`，并核对 `example`。编译、Flash 校验与应用实际启动是三个不同检查。

查看端口：`python -m serial.tools.list_ports -v`。查看日志：`python -m serial.tools.miniterm COM27 115200`（替换实际端口，Ctrl+] 退出）；基础版 CDC 每秒输出状态，输入操作另输出 `INPUT` 事件。烧录或网页连接前关闭串口终端。

基础版运行正常时，访问 [官网固件页面](https://micro.diyshare.cn/firmware/codex-micro/)，连接设备后使用该页面的固件安装功能。网站通过 CDC 1200 波特率使设备进入 ROM，执行完整安装并读取实际启动版本。基础版不支持正式版签名 A/B 更新协议，不要使用售后“恢复出厂设置”代替普通固件安装。

**修改时保留 `transport/usb.cpp` 中的 CDC 初始化、1200 波特率处理及进入 ROM 的完整链路。** 仅枚举 CDC 串口不足以恢复。如果移除了入口、禁用了 USB 或应用无法启动，可能需要硬件下载通道；不保证任意损坏固件都能免按键恢复。

## 示例与目录

| 示例 | 行为 |
|---|---|
| codex | 13 键、旋钮和摇杆向桌面发送事件；桌面下发 Agent 状态和灯光；USB 数据连接优先，断开后开启单主机蓝牙 |
| selftest | 不发送桌面输入；依次点亮 21 颗灯和 3 颗指示灯，输入事件输出 CDC 日志并短鸣；USB 日志与 BLE 测试可同时使用 |
| keyboard | 13 键演示 A～M，USB/BLE 标准键盘最多同时六键；按下对应灯变绿 |

- `main/board`：引脚、输入事件、ADC、触摸、LED 与蜂鸣器。
- `main/transport`：USB、BLE、独立配对存储与下载模式。
- `main/protocol`：可在电脑上测试的协议核心，不依赖硬件。
- `main/app_main.cpp`：示例业务；从这里修改按键行为。
- `tools`：构建、进入下载模式、备份烧录与打包。

蓝牙发现名称沿用兼容身份 `Codex Micro`，版本查询区分基础版。只保存一台主机；更换主机前长触摸至少 3 秒再松开，或 USB 发送 `BLE_CLEAR CONFIRM`。清理仅作用于基础版绑定；电脑也应删除基础版旧配对记录后重新配对。插入 USB 数据连接时暂停 BLE，单纯充电不等于 USB 已连接。

蓝牙部分提供 ESP-IDF 5.5.4 自带的 NimBLE 连接库和最小 HID 连接示例，入口为 `main/transport/ble.cpp`；构建时按固定 SDK 版本获取依赖，无需私有蓝牙库。基础交付范围为库接入、配对及连接通信示例；重启重连、异常恢复和长期稳定性调优由开发者按应用需要扩展，不作为基础工程发布条件。Windows 首次配对及加密通信已验证，重启后重连存在已知问题，详见验证记录。

## 开发资料

- [硬件接口及例子](docs/hardware.md)
- [协议与扩展示例](docs/protocol.md)
- [兼容性与验证记录](docs/validation.md)
- [版本记录](CHANGELOG.md)
- [许可](LICENSE)与[第三方说明](THIRD_PARTY_NOTICES.md)

主机测试：`python tests/run.py --idf-path <ESP-IDF目录>`，需要 C++17 的 g++。Wi-Fi 默认不初始化；若自行扩展，可参考 ESP-IDF Wi-Fi 示例，并使用自己的配置命名空间，勿改写设备已有配置。

本工程仅提供基础实现，不含正式产品版的专项重连恢复、三槽管理、性能调度、持久诊断、电池调优、宏系统和正式签名更新代码。MIT 许可仅覆盖本包的自有源码，不覆盖其他固件、生产资料、商标及第三方专有软件。
