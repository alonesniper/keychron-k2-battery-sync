# Keychron K2 / K3 Battery Sync for macOS

**本项目 Fork 自 [LokHsu/keychron-k3-battery-sync](https://github.com/LokHsu/keychron-k3-battery-sync)。** 感谢 LokHsu 实现 K3 的电量读取、系统电池同步、低电量提醒和后台服务。本 Fork 沿用这套实现，增加普通蓝牙版 **Keychron K2** 支持，保留 K3 的读取逻辑、服务名和控制脚本。

在普通版 K2 上已实机验证，macOS「系统设置 → 蓝牙」的设备行和原生「电池」小组件都能显示键盘上报的电量百分比。菜单栏图标默认隐藏，隐藏后仍会同步电量。无需刷固件。

<img src="assets/keychron-k3-battery-sync.jpg" alt="上游项目的 Keychron K3 展示图" width="720">

*上图来自 LokHsu 的原项目，展示的是 K3。*

## 兼容范围

- 仅匹配蓝牙 HID 产品名为 `Keychron K2` 或 `Keychron K3` 的设备。K3 沿用上游支持，本 Fork 未用 K3 实机复测。K2 Pro、K2 Max 等其他型号不在支持范围内。
- 一次同步一把键盘。K3 和 K2 同时连接时优先 K3。
- 百分比来自键盘固件，无法据此测量实际电池容量或判断充电状态。控制中心下拉菜单的电量图标尚未验证。
- 同步依赖 macOS 的 IOKit 私有接口，系统更新可能影响显示。服务退出或键盘断开后，配件电源记录会撤销。

## 从本 Fork 源码安装

需要 macOS 和 Swift 编译器，可通过 Xcode 或 Xcode Command Line Tools 获取。请在打算长期保留的目录中执行以下命令。安装脚本会把当前目录中服务程序的绝对路径写入当前用户的 LaunchAgent，安装后请勿移动或删除该目录。

K2 和 K3 共用 `K3BatterySyncService`。如果已安装上游版本，请先用旧目录中的 `./K3BatterySync.sh stop` 停止旧服务。

```bash
git clone https://github.com/alonesniper/keychron-k2-battery-sync.git
cd keychron-k2-battery-sync
./build.sh
./K3BatterySync.sh hide
./K3BatterySync.sh install
```

`hide` 会在首次启动前保存隐藏设置。`install` 会立即启动服务，并在当前用户登录时自动加载。

### 授予「输入监控」权限

macOS 需要这项权限才能读取键盘的 HID 电量报告。服务只请求电量报告，不记录按键。终端能读取电量时，登录启动的服务仍可能需要单独授权。

1. 在「系统设置 → 隐私与安全性 → 输入监控」中开启 `K3BatterySyncService`。
2. 如果没有弹窗或列表中找不到服务，在源码目录运行 `echo "$PWD/K3BatterySyncService"`，复制输出的完整路径。点击设置中的 `+`，按 `⌘⇧G` 粘贴路径，添加并开启权限。
3. 回到源码目录，重启服务并查看状态。

```bash
./K3BatterySync.sh restart
./K3BatterySync.sh status
```

未授权时服务会退出，授权后需要重启服务。重新编译后若原授权失效，请从输入监控列表移除旧条目，再按上述步骤添加新程序。

连接键盘后，检查 `status` 中的 `input_monitoring` 是否为 `granted`，以及 `product` 和 `percent` 是否显示设备名和电量。也可用 `pmset -g accps` 核对系统配件电源，再查看蓝牙设置或「电池」小组件。

## 常用命令

在源码目录中运行以下命令。

| 命令 | 作用 |
| --- | --- |
| `./K3BatterySync.sh status` | 查看启动项、进程和最近一次状态 |
| `./K3BatterySync.sh restart` | 重启服务 |
| `./K3BatterySync.sh stop` / `start` | 停止并禁用登录自启 / 重新启用并启动 |
| `./K3BatterySync.sh hide` / `show` | 隐藏 / 显示菜单栏图标，偏好会保留 |
| `./K3BatterySync.sh debug on` / `off` | 开启 / 关闭调试日志，默认关闭 |
| `./K3BatterySync.sh uninstall` | 停止服务并移除登录启动项 |

## 工作原理

服务按蓝牙传输类型和完整设备名匹配键盘。连接、唤醒或解锁时主动读取 HID 输入报告 3，连接期间每 120 秒轮询一次，锁屏或断开时暂停轮询。电量降至 20% 和 10% 时按型号分别提醒，回升到 22% 后重置提醒。

K2 的报告共 8 字节，`byte[1]` 是电量百分比，`byte[2..<8]` 是蓝牙地址。服务用实际设备名和大写、冒号分隔的地址向 macOS 注册键盘配件电源。K2 报告缺少完整地址时不发布。菜单和状态文件不显示蓝牙地址。

## 项目结构

```
keychron-k2-battery-sync/
  build.sh                   编译脚本
  K3BatterySync.sh           控制脚本（install / status / restart …）
  K3BatterySyncService       编译产物（实际运行的服务）
  Sources/
    main.swift               菜单栏 + 轮询 + 生命周期
    K3.swift                 读 HID report 3 + 权限
    PowerSource.swift        注册配件电源（IOKit SPI）
    Watcher.swift            HID 设备进出回调
    Notifier.swift           系统横幅
    Prefs.swift              落盘偏好 + 跨进程广播
  k3-battery-read/           验证思路能否套到别的键盘
```

## 参考

- [LokHsu/keychron-k3-battery-sync](https://github.com/LokHsu/keychron-k3-battery-sync) 提供本 Fork 的原始 K3 实现。
- [bkovacev/keychron-macos](https://github.com/bkovacev/keychron-macos) 同样使用 macOS 的配件电源机制。
