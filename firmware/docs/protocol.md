# 基础通信协议

这是当前设备互操作契约的独立实现，不是上游承诺长期稳定的公开 API。实测宿主版本见验证记录。

USB 与 BLE 都使用 Vendor HID Report ID **6**。USB 库把 ID 与数据分开；电脑 HID API 通常发送 64 字节（首字节为 6）。BLE GATT Report Reference 标识为 6，特征值仅发送 63 字节。HID Usage Page=0xFF00、Usage=1。

63 字节报文：byte 0 为通道 2；byte 1 为有效负载长度 0～61；byte 2 起为 UTF-8 JSON 片段；剩余补零。JSON 可跨多帧，发送端在 JSON 后加换行。接收端识别完整对象并正确处理字符串转义。USB / BLE 独立重组，最大 4096 字节、32 层嵌套，半包超时 1 秒。蓝牙 Vendor 通知要求已加密、订阅且 ATT MTU ≥66。

## 请求与响应

```json
{"id":1,"method":"sys.version"}
{"id":1,"result":{"version":"0.1.0-ai-micro-basic"}}
```

`device.status` 返回固件身份、profile_index=0、layer_index=0、连接和外设状态；有效采样时才带数值 `battery` 与布尔 `is_charging`。CDC 的 `STATUS` / `UPDATE_INFO` 返回同一份状态，前缀分别为 `CMSTATE\t` / `CMUPDATE_INFO\t`。

```json
{"id":2,"method":"v.oai.thstatus","params":[{"id":0,"c":255,"b":0.3,"e":"breath","s":0.5}]}
{"id":3,"method":"v.oai.rgbcfg","params":{"ambient":{"c":16711680,"b":0.1,"e":"solid"},"keys":{"c":65280,"b":0.1,"e":"solid"}}}
```

灯光 `c` 为 0xRRGGBB 的十进制整数；`b` 亮度和 `s` 速度取 0～1；Agent id=0～5。效果编号 0～6 对应 off、solid、snake、rainbow、breath、gradient、shallowBreath，基础版使用简单演示动画，不保证与其他固件动画逐帧一致。缺失的灯光字段保留前值；一批参数有误则整批拒绝。扩展字段 `sa` / `sk` 当前不实现同步效果。

普通请求带数字或字符串 id；响应回传原 id。不带 id 的通知不会收到响应。未知方法返回 -32601，参数错误返回 -32602，JSON 错误返回 -32700。未实现多层配置、AppSense、文件 RPC、宏系统及在线 OTA；不对未实现方法返回成功。

## 设备事件

```json
{"method":"v.oai.hid","params":{"k":"AG00","act":1,"ag":0}}
{"method":"v.oai.hid","params":{"k":"ACT07","act":0}}
{"method":"v.oai.hid","params":{"k":"ENC","act":1}}
{"method":"v.oai.hid","params":{"k":"ENC_CC","act":1}}
{"method":"v.oai.rad","params":{"a":0.75,"d":1}}
```

按下 act=1、释放 act=0。AG00～AG05 携带 ag=0～5。旋钮方向事件使用 ENC_CW / ENC_CC；基础版保留本设备约定的方向映射。摇杆角度 a：右=0、下=0.25、左=0.5、上=0.75；活动 d=1，回中 a=0、d=0。

## 增加自定义方法

在 `main/protocol/protocol.cpp` 的方法分派中增加分支，返回新建的 cJSON 对象，例如：

```cpp
else if (std::strcmp(m->valuestring, "example.hello") == 0) {
    result = cJSON_CreateObject();
    cJSON_AddStringToObject(result, "message", "Hello AI Micro");
}
```

给新增方法补充主机请求测试；不要改变既有 Report 6 帧结构，也不要让未授权的网络服务透传任意系统命令。标准键盘使用独立 Report 1，8 字节键盘报告，与 Report 6 不混用。
