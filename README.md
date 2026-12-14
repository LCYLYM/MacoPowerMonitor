<div align="center">

<img src="docs/images/app-icon.png" alt="Maco Power Monitor icon" width="112" />

# Maco Power Monitor

Native macOS menu bar power monitor for Apple Silicon.  
面向 Apple Silicon 的原生 macOS 状态栏电源监控工具。

Real battery, adapter and power telemetry.  
真实电池、适配器与功耗遥测。

Compact glass panel. No fake data.  
紧凑液态玻璃面板，无虚拟数据。

[![Release](https://img.shields.io/github/v/release/LCYLYM/MacoPowerMonitor?display_name=tag&style=for-the-badge)](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/LCYLYM/MacoPowerMonitor/total?style=for-the-badge)](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-13%2B-1f6feb?style=for-the-badge)](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-6.2-f05138?style=for-the-badge)](https://www.swift.org/)
[![License](https://img.shields.io/github/license/LCYLYM/MacoPowerMonitor?style=for-the-badge)](LICENSE)

[Download Latest Release](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest) • [DMG Installer](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest/download/MacoPowerMonitor-v0.4.0-macos.dmg) • [ZIP Package](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest/download/MacoPowerMonitor-v0.4.0-macos.zip) • [Report Bug](https://github.com/LCYLYM/MacoPowerMonitor/issues/new?template=bug_report.md) • [Request Feature](https://github.com/LCYLYM/MacoPowerMonitor/issues/new?template=feature_request.md)

</div>

---

## English

Click the menu bar battery to check power, charge and remaining time. Scroll for battery health, session changes and app energy use. The grid and heart buttons jump to apps and battery health. Click the title to return to the top.

It focuses on three things:

- Real system data only
- Low overhead native menu bar UX
- Dense, readable power insights without fake precision

### Preview

Panel shown with example data.

<p align="center">
  <img src="docs/images/overview.png" alt="Overview screenshot" width="380" />
  <img src="docs/images/analysis.png" alt="Battery analysis screenshot" width="380" />
</p>

### Why It Feels Different

- Native all the way: built with `SwiftUI + AppKit + IOKit`, no Electron, no embedded browser runtime
- Real metrics only: battery, adapter and process-energy data come from macOS system interfaces and commands
- Compact by design: click the menu bar icon, inspect what matters, dismiss and move on
- High signal UI: system input, battery output, recharge flow, current, battery health and top energy users in one place
- Honest constraints: when a metric needs admin permission or cannot be read reliably, the app says so instead of inventing numbers

### Highlights

| Feature | Why it matters |
| --- | --- |
| Menu bar status icon | Open the dashboard instantly with one click |
| Compact glass panel | Feels native to macOS and stays out of the way |
| Formal app icon and DMG installer | Drag-to-Applications setup that feels ready for public release |
| Multi-select chart toggles | Show `Power`, `Battery`, and `Current` together |
| Bidirectional power view | Separate `System Input`, `Battery Output`, and `Battery Recharge` clearly |
| Charge and discharge current | Understand battery flow direction without ambiguous mixed lines |
| Real battery health metrics | Design capacity, full charge capacity, cycle count, health, voltage and temperature |
| Background keepalive setting | Keep the app less likely to be automatically terminated while staying lightweight |
| Launch at login setting | Start the menu bar monitor automatically after user login |
| Top energy processes | Spot which apps are draining power right now |
| On-demand SoC sampling | CPU / GPU / ANE breakdown when you explicitly allow privileged sampling |

### Install

#### Option 1: Install with the DMG

1. Open [Latest Release](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest)
2. Download `MacoPowerMonitor-v0.4.0-macos.dmg`
3. Open the DMG
4. Drag `MacoPowerMonitor.app` into `Applications`
5. Launch the app from `Applications` or Spotlight

#### Option 2: Download the ZIP

1. Open [Latest Release](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest)
2. Download `MacoPowerMonitor-v0.4.0-macos.zip`
3. Unzip it
4. Move `MacoPowerMonitor.app` into `Applications`
5. Launch the app and click the menu bar icon

#### Option 3: Build from source

Requirements:

- macOS 13 or newer
- Xcode Command Line Tools or full Xcode

```bash
swift build
swift run
```

#### Option 4: Package locally

```bash
./scripts/package_app.sh
open dist/MacoPowerMonitor.app
```

To build the DMG installer locally:

```bash
./scripts/build_dmg.sh
open dist/MacoPowerMonitor.dmg
```

To create the same release-style DMG, ZIP and checksum files used for GitHub Releases:

```bash
./scripts/build_release_assets.sh
```

### Find a battery drain

Open **续航分析** and select battery or external power. Pick the last hour, 24 hours or ten days, then select an hour to compare apps during that period. Battery hours are ordered by percentage points lost. Use the export button to save the current selection as CSV.

- Average CPU uses one core as 100%. Disk writes and interrupt wakeups are separate counters. These help identify activity that coincides with drain. They cannot assign exact watts to an app.
- Approximately every five minutes, the app reads accessible process counters and groups helpers under the outer app name. A process that exits between measurements can be missed. Protected processes may be unavailable. Historical v0.3 data has no app counters.
- The hourly view assigns intervals to their ending hour. Sleep, source changes and long gaps break measurements. The timer stops for sleep, and the app holds no sleep-prevention assertion.
- **记录应用活动** controls new local activity logging. Compressed records include names, CPU time, write bytes and interrupt wakeups. Paths, command arguments and hardware serial numbers are excluded. CSV exports include app names.

### Sampling and storage

- The app samples through IOKit about every five minutes, also responding to power-source changes and wake. Open the panel or press ⌘R for a fresh reading. Hover over charts to compare averages in the same time slot.
- Samples are buffered for about 30 minutes and appended to daily files. Sleep and normal quit drain the buffer. A crash can lose the pending batch. Disable **保存到本机** in Settings for in-memory history only. Existing files are preserved.
- The chart window covers ten days. Fully expired daily files are removed during a later save. The legacy JSON is read only for the transition and left in place for rollback.
- Run `./scripts/test.sh` to check storage, sampling and parsing.

### Data Sources

The monitor reads macOS power and process counters locally.

- `IOPowerSources` / `IOPSGetPowerSourceDescription`
- `proc_pid_rusage` / `proc_listallpids`
- `IOPSCopyExternalPowerAdapterDetails`
- `IORegistryEntryCreateCFProperties` · `AppleSmartBattery`
- `system_profiler SPPowerDataType -json`
- `top -l 2 -s 1 -n 12 -o power -stats pid,command,cpu,mem,power`
- `powermetrics`

Notes:

- Viewing app energy starts a short `top` measurement, cached for five minutes. Battery health queries `system_profiler` at most once per day per run.
- `powermetrics` runs on manual authorization or when the chip section comes into view with passwordless sampling enabled (ten-minute cooldown).
- The app does not fill missing fields with fabricated estimates

### What The Charts Mean

- `Power`: system input, battery output and battery recharge are shown as separate flows
- `Battery`: battery percentage history
- `Current`: discharge current and charge current are separated instead of mixed together

This is intentional.  
Adapter rated wattage, actual system input and battery-side flow are not the same thing, so the app keeps them distinct.

### Privacy and Security

- No telemetry upload
- No third-party analytics SDK
- No cloud account requirement
- No hidden background elevation loop
- Local history uses `~/Library/Application Support/MacoPowerMonitor/trend-*.jsonl`

### Project Structure

```text
Sources/MacoPowerMonitor/App
Sources/MacoPowerMonitor/Core
Sources/MacoPowerMonitor/Services
Sources/MacoPowerMonitor/Support
Sources/MacoPowerMonitor/UI
scripts
docs/images
```

- `App`: menu bar lifecycle, floating panel and app startup behavior
- `Core`: core models and chart series definitions
- `Services`: system collectors, persistence, scheduling and privileged sampling
- `Support`: constants, formatting, paths and helpers
- `UI`: dashboard layout, charts, settings and reusable components

### Development Principles

- No mocked battery or power data
- Public or system-backed data sources first
- Low wake-up cost and lightweight background behavior
- Clear distinction between rated power, current input and battery flow
- Modular architecture for future expansion

### Roadmap

- Battery event timeline
- Historical export
- Adapter mismatch and thermal alerts
- Broader Apple Silicon validation

### Contributing

- Contribution guide: [CONTRIBUTING.md](CONTRIBUTING.md)
- Security policy: [SECURITY.md](SECURITY.md)

### License

Released under the [MIT License](LICENSE).

---

## 中文

点菜单栏电池查看功率、电量和预计时间。向下滚动可查看本次会话、电池健康、应用能耗和芯片功耗。点顶部四格或心形图标直达应用和电池，点标题回到顶部。

它专注三件事：

- 只展示真实系统数据
- 保持低开销、原生状态栏体验
- 用紧凑但高信息密度的方式呈现功耗细节

### 预览

截图使用示例数据。

<p align="center">
  <img src="docs/images/overview.png" alt="总览截图" width="380" />
  <img src="docs/images/analysis.png" alt="续航分析截图" width="380" />
</p>

### 为什么它更值得装

- 完全原生：基于 `SwiftUI + AppKit + IOKit`，不是 Electron，也不是网页壳
- 不造数据：电池、电源适配器、进程能耗等信息都来自 macOS 系统接口或系统命令
- 足够轻：常驻状态栏，点开即看，用完即关，不占 Dock，不打断工作流
- 信息更有用：把系统输入、电池输出、回充、电流、健康度和高耗电应用集中在一个面板里
- 对限制诚实：拿不到的数据不会用猜测值硬补，需要管理员权限的指标会明确说明

### 功能亮点

| 功能 | 价值 |
| --- | --- |
| 状态栏图标 | 一眼看到当前电池状态，点击即可展开面板 |
| 紧凑玻璃面板 | 更贴近 macOS 原生风格，视觉轻但信息密度高 |
| 正式 App 图标与 DMG 安装包 | 拖入 `Applications` 即可安装，公开发布更完整 |
| 多选图表切换 | `功耗 / 电量 / 电流` 可以同时显示，不用来回切图 |
| 双向功率视图 | 清晰区分 `系统输入`、`电池输出`、`电池回充` |
| 充放电电流拆分 | 不把正负方向混在一起，更容易理解当前流向 |
| 真实电池健康指标 | 设计容量、满充容量、循环次数、健康度、电压、温度 |
| 后台保活设置 | 在保持轻量的前提下，降低应用被系统自动终止的概率 |
| 开机自启设置 | 登录当前用户后自动启动状态栏监控 |
| 高耗电进程列表 | 更快定位当前最耗电的应用 |
| 按需 SoC 采样 | 在你主动授权时，获取 CPU / GPU / ANE 分项功耗 |

### 安装

#### 方式一：使用 DMG 安装包

1. 打开 [Latest Release](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest)
2. 下载 `MacoPowerMonitor-v0.4.0-macos.dmg`
3. 打开 DMG
4. 将 `MacoPowerMonitor.app` 拖动到 `Applications`
5. 在 `Applications` 或 Spotlight 中启动应用

#### 方式二：下载 ZIP 压缩包

1. 打开 [Latest Release](https://github.com/LCYLYM/MacoPowerMonitor/releases/latest)
2. 下载 `MacoPowerMonitor-v0.4.0-macos.zip`
3. 解压
4. 将 `MacoPowerMonitor.app` 移动到 `Applications`
5. 打开应用并点击状态栏图标

#### 方式三：从源码运行

要求：

- macOS 13 或更高版本
- Xcode Command Line Tools 或完整 Xcode

```bash
swift build
swift run
```

#### 方式四：本地打包 `.app`

```bash
./scripts/package_app.sh
open dist/MacoPowerMonitor.app
```

如果你想在本地生成 DMG 安装包：

```bash
./scripts/build_dmg.sh
open dist/MacoPowerMonitor.dmg
```

如果你想生成和 GitHub Release 相同格式的 DMG、ZIP 以及校验文件：

```bash
./scripts/build_release_assets.sh
```

### 排查续航

点 **续航分析**，选择电池或外接电源，再选最近 1 小时、24 小时或 10 天。电池模式按掉电量列出时段，点某一小时可查看当时活跃的应用。右上角可导出当前选择的 CSV。

- CPU 占用以单核 100% 计。写入量和中断唤醒次数独立统计。排行用于定位同时发生的活动，不能据此断定单个应用消耗了多少瓦。中断唤醒也不代表电脑从睡眠中醒来。
- 约每 5 分钟读取可访问的进程计数，按外层应用名称归并辅助进程。权限受限的进程、两次采样间已退出的进程可能缺失。v0.3 旧数据没有进程计数。
- 统计间隔归入结束时刻所在的小时。切换电源、睡眠和长时间断档会中断统计。睡眠时停采，唤醒后重新建立基线，不申请阻止系统睡眠的电源断言。
- 设置中的「记录应用活动」控制后续记录。压缩保存应用名、CPU 用时、写入字节数与中断唤醒次数。新记录不保存路径、命令行参数和设备序列号。导出的 CSV 包含应用名。

### 采样与存储

- 常驻时约每 5 分钟通过 IOKit 采样一次，切换电源和唤醒时更新。打开面板或按 ⌘R 获取新读数。悬停图表可对照同一时段的均值。
- 约每 30 分钟把新增记录追加到按天分开的文件，睡眠和正常退出时补存。异常退出可能丢失尚未写入的一批。关闭设置中的「保存到本机」后，新样本只在内存中保留，原文件保留。
- 图表覆盖最近 10 天，后续保存时清理整天过期的文件。旧版 JSON 在过渡期只读，保留供回退使用。
- 运行 `./scripts/test.sh` 验证存储、采样和解析。

### 数据来源

界面中的指标都基于真实 macOS 数据源。

- `IOPowerSources` / `IOPSGetPowerSourceDescription`
- `proc_pid_rusage` / `proc_listallpids`
- `IOPSCopyExternalPowerAdapterDetails`
- `IORegistryEntryCreateCFProperties` · `AppleSmartBattery`
- `system_profiler SPPowerDataType -json`
- `top -l 2 -s 1 -n 12 -o power -stats pid,command,cpu,mem,power`
- `powermetrics`

说明：

- 查看应用能耗时短暂运行 `top`，缓存 5 分钟，可手动刷新。查看电池健康时查询 `system_profiler`，每次启动后最多每天一次。
- 手动授权时调用 `powermetrics`。启用免密采样后，芯片功耗区域可见时还会自动尝试，两次自动尝试至少相隔 10 分钟。
- 缺失字段不会用模拟值或伪造估算补齐

### 图表含义

- `功耗`：分别显示系统输入、电池输出和电池回充
- `电量`：展示电池百分比历史
- `电流`：把放电电流和充电电流分开，不混在一条线里

这是刻意设计。  
适配器额定功率、当前系统输入功率、电池侧功率流向，本来就不是同一个概念，所以界面不会把它们混为一谈。

### 隐私与安全

- 不上传遥测数据
- 不接入第三方分析 SDK
- 不需要云账号
- 不做隐藏的后台持续提权
- 历史文件位于 `~/Library/Application Support/MacoPowerMonitor/trend-*.jsonl`

### 项目结构

```text
Sources/MacoPowerMonitor/App
Sources/MacoPowerMonitor/Core
Sources/MacoPowerMonitor/Services
Sources/MacoPowerMonitor/Support
Sources/MacoPowerMonitor/UI
scripts
docs/images
```

- `App`：状态栏生命周期、浮动面板与启动逻辑
- `Core`：核心模型和图表序列定义
- `Services`：系统采集、持久化、调度与管理员采样
- `Support`：常量、格式化、路径和辅助工具
- `UI`：面板布局、图表、设置页与复用组件

### 开发原则

- 不使用模拟电池或功耗数据
- 优先使用公开接口或系统级真实数据源
- 优先保证低唤醒和低开销
- 明确区分额定功率、当前输入和电池流向
- 保持模块化，方便后续继续扩展

### 路线图

- 电池事件时间线
- 历史数据导出
- 适配器不匹配与温度告警
- 更广泛的 Apple Silicon 机型验证

### 参与贡献

- 贡献指南：[CONTRIBUTING.md](CONTRIBUTING.md)
- 安全策略：[SECURITY.md](SECURITY.md)

### 许可证

本项目基于 [MIT License](LICENSE) 开源。
