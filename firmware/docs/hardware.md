# 硬件接口

适配 ESP32-S3-WROOM-1-N16R8（16 MB Flash / 8 MB Octal PSRAM）的 AI Micro。不同引脚版本不能直接套用。

| 外设 | GPIO / 使用方式 |
|---|---|
| 蜂鸣器 | 1，LEDC PWM；`board.tone(2700, 120)`，最长 2 秒 |
| 电源功能键 | 2，低有效；只报告事件，硬件长按关机保持原电路行为 |
| WS2812B-2020-V6 | 3，21 颗，GRB 串行数据；RMT 输出 |
| 电池 | 4 / ADC1_CH3，分压系数 2；使用芯片 ADC 校准 |
| 触摸 | 7，启动基准 + 5% 门限；上电请勿触摸 |
| 摇杆 | X=10 / ADC1_CH9，Y=9 / ADC1_CH8；启动回中，输出四方向及回中 |
| EC11 | A=13，B=12，按压=11；上拉输入 |
| 74HC165 | CP=14，PL=21，CE=47，串行输入=48 |
| USB | D−=19，D+=20，保留给 HID / CDC 和 ROM 下载 |
| 指示灯 | 上=40，中=39，下=38，低有效 |
| 充电 / 充满 | 41 / 42，均为低有效状态输入 |

`main/board/pins.hpp` 是引脚、键位和灯珠索引的唯一代码来源。74HC165 读取 16 位，按下为 0；面板位置 ID 及位号：

| ID | AG00 | AG01 | AG02 | AG03 | AG04 | AG05 | ACT06 | ACT07 | ACT08 | ACT09 | ACT10 | ACT11 | ACT12 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 扫描 bit | 9 | 15 | 7 | 8 | 11 | 14 | 3 | 4 | 10 | 13 | 6 | 5 | 12 |
| 灯珠 index | 20 | 19 | 15 | 16 | 17 | 18 | 14 | 13 | 12 | 11 | 8 | 9 | 10 |

环境灯为 index 0～7。接口索引从 0 开始，GPIO、扫描 bit、面板位置与灯珠 index 是不同概念。

```cpp
board.pixel(20, 0x00FF00, 0.15f); // Agent 1，绿色，15% 亮度
board.region(0, 0x0000FF, 0.10f); // 环境灯
board.region(1, 0xFFFFFF, 0.10f); // 七颗 Command 灯
board.indicators(0b101);          // 上、下指示灯
board.show();                    // 发送改变后的灯光
```

默认 Codex 示例会每帧应用宿主灯光；自己的灯光业务请替换该调用，或使用 keyboard 示例。所有 Board 接口应从主循环使用，避免多个任务同时控制 RMT / ADC。

输入事件为 `InputEvent {kind,index,pressed}`：Key index=0～12，Encoder index=±1，EncoderPress/Touch/Power 使用 pressed，Joystick index 对应 `Direction`。通过替换 `app_main.cpp` 的 `input()` 实现自己的业务。

例如，将 keyboard 示例的第一个键由 A 改为 Tab：在该示例分支定义映射表，并把填充报告时的 `char(4+k)` 改为 `char(keycodes[k])`，然后重新构建 keyboard。

```cpp
static constexpr uint8_t keycodes[13] = {
    0x2B, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A,
    0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10
}; // Tab、B～M；这里是 USB HID usage，不是 ASCII。
```

电池百分比是 3.3～4.2 V 的简单线性估算，不包含电池实测曲线补偿；ADC 无校准结果时不报告有效电量。摇杆原始 ADC 可读，但本硬件四方向操作不等于连续精密模拟摇杆。

基础配置位于 `basic_nvs`：0xC30000、大小 0x10000。保留主 NVS 0x9000～0xEFFF，以及其他固件数据区；禁止初始化失败时整片擦除。蓝牙使用单独静态随机地址及该分区的 `ble` 命名空间，不读写正式版绑定。
