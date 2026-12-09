# 🏝️ DeskIsle 桌岛

> **从零到一，把一张空桌面造成为你打理文件的浮岛**  
> *一份按真实搭建顺序组织的工程实现指南：每章回答「这一步要解决什么、怎么做、怎么验证」*

<div align="center">
  <img src="assets/icon.png" width="140" height="140" alt="DeskIsle App Icon" />
  <p><strong>桌面秩序浮岛 · 顶端灵动中枢</strong></p>
  <p>毫秒级文件映射 · 原生系统底层穿透 · 全屏无缝隔离 · 0.0% 待机能耗</p>
  <p>
    <img src="https://img.shields.io/badge/macOS-Swift%205.9%2B%20%7C%20AppKit%20%2B%20SwiftUI-orange" alt="macOS Platform" />
    <img src="https://img.shields.io/badge/Windows-.NET%208%20%7C%20WPF%20%2B%20Win32-blue" alt="Windows Platform" />
    <img src="https://img.shields.io/badge/Schema-v5%20screenKey-success" alt="Schema v5" />
  </p>
</div>

---

> [!IMPORTANT]
> **怎么读这份文档**：它按「从零造出 DeskIsle」的顺序排列——先想清楚为什么做、定好不可回头的契约，再一块一块把窗口、内容、隐私、布局、多屏、可靠性装上，最后验证和交付。想按顺序学就从头读；只想查某个功能，直接翻 [§13 功能对齐矩阵](#13-功能对齐矩阵速查) 或 [§15 避坑录](#15-避坑录设计与事故复盘)。
>
> **两端关系**：macOS 原生版（`mac/`）是唯一行为基线，新特性先在 Mac 落地，Windows 端（`windows/`）照这套契约对齐；没对齐的地方以 Mac 为准，不要反过来改 Mac。配置结构是 **Schema v5**（稳定键 `screenKey` + 创建屏 `createdScreenKey`）。测试数量以 `swift test` / `dotnet test` 的当次输出为准，本文不写死用例个数。

---

## 📖 搭建路线图

| 阶段 | 章节 | 造出什么 |
|---|---|---|
| **想清楚** | [1. 为什么是桌岛](#1-为什么是桌岛) | 问题定义、原生选型、设计哲学 |
| **立柱子** | [2. 工程骨架](#2-工程骨架三层解耦) · [3. 不可回头的契约](#3-不可回头的契约) | 三层分层、可测性、几何/坐标/Schema/字号口径 |
| **第一块窗口** | [4. 让一块窗口浮在桌面上](#4-让一块窗口浮在桌面上) | 层级、穿透、伸缩、磁吸、折叠、锁定、自适应 |
| **填内容** | [5. 映射文件夹](#5-映射文件夹) · [6. 待办](#6-待办清单) · [7. 便签](#7-随手便签) | 三类分区 |
| **加能力** | [8. 分区密码遮挡](#8-分区密码遮挡) · [9. 布局算法](#9-布局算法把窗口摆整齐) | 隐私、自动排布 |
| **连成系统** | [10. 多屏与坐标系](#10-多屏与坐标系) · [11. 全局工具](#11-全局工具) · [12. 配置容灾](#12-配置容灾与-schema-迁移) | 多显示器、顶栏、搜索、预设、数据安全 |
| **验证交付** | [13. 功能对齐矩阵](#13-功能对齐矩阵速查) · [14. 构建测试与部署](#14-构建测试与部署) | 双端对齐、对拍、打包部署 |
| **回望** | [15. 避坑录](#15-避坑录设计与事故复盘) | 踩过的坑、下线的功能 |

---

## 1. 为什么是桌岛

**这一步要解决什么**：确定这个产品到底替用户解决什么，以及用什么技术路线能真正做到——这决定了后面所有架构选择。

### 1.1 桌面收纳的本质痛点

计算机桌面原本被设计为工作记忆的延伸，但在高强度生产力场景中迅速退化为「临时文件垃圾场」：

1. **真实文件杂乱无章**：文件随机堆放，遮挡壁纸且查找困难；传统文件夹需要反复双击窗口钻取，流程割裂。
2. **割裂的工作流组件**：用户要在桌面、Finder / 资源管理器、待办软件、随手记事本之间频繁切换窗口。
3. **传统整理软件笨拙**：占用大量常驻内存、界面陈旧、强行接管桌面甚至破坏原生快捷键与壁纸交互。

### 1.2 为什么必须原生：从 Electron 到 Native

最初探索过 Electron，但在桌面底层基础设施上撞到物理极限，最终确立双原生路线：

```mermaid
flowchart TD
    A["桌面效率工具核心诉求"] --> B["底层穿透与窗口层级"]
    A --> C["操作系统级原生拖拽协议"]
    A --> D["近乎零能耗常驻运行"]

    B -->|"Electron 缺陷"| B1["无法非分区区域 100% 穿透至壁纸层<br/>窗口层级无法优雅置于图标与普通窗口之间"]
    B -->|"Native 解决"| B2["macOS: kCGDesktopIconWindowLevel + 1<br/>Windows: HWND_BOTTOM + WM_NCHITTEST"]

    C -->|"Electron 缺陷"| C1["HTML5 Drag&Drop 无原生 File Promise<br/>拖出只能复制，感知不到系统移动与回收站"]
    C -->|"Native 解决"| C2["macOS: NSFilePromiseProvider 同卷移动/跨卷复制<br/>Windows: DataObject FileDrop + SettleDelay 保护"]

    D -->|"Electron 缺陷"| D1["Chromium 渲染进程待机内存 150MB+，周期唤醒"]
    D -->|"Native 解决"| D2["Swift/AppKit: 内存 ~30MB，待机 CPU 0.0%<br/>.NET 8 WPF: 原生 Win32 消息循环"]
```

### 1.3 三条设计哲学

- **浮岛隐喻（Spatial Isle）**：把刻板的文件窗口解构成散落桌面的毛玻璃浮岛，连续曲率圆角 + 微妙微距阴影。
- **按形状穿透**：光标不在分区或顶栏的可见形状上时，点击直接落到桌面或下面的应用，不拦截桌面右键与壁纸。
- **零污染开箱**：首次安装不预置演示数据，给用户一张纯净桌面；绝不抢占系统原生桌面交互。

---

## 2. 工程骨架：三层解耦

**这一步要解决什么**：双端要做到交互逻辑、数学运算、排版几何严丝合缝，同时各用各的原生 UI 渲染。办法是把「能纯算的」全部下沉成无平台依赖的库，UI 层只负责呈现。

### 2.1 三层架构蓝图

```mermaid
flowchart TD
    subgraph Layer1 ["第 1 层：无平台依赖纯逻辑层 (Pure Domain Engine)"]
        Core["DeskIsleCore / C# Core Services"]
        Core --> M1["QueryMatcher: 5 档模糊搜索匹配"]
        Core --> M2["TypeToSelect: 键盘首字母跳转状态机"]
        Core --> M3["FileSelection: 单选/区间/反选状态机"]
        Core --> M4["FileKinds: 类型识别与默认动作分派"]
        Core --> M5["FileSorting: 严格弱序与稳定排序"]
        Core --> M6["PathOwnership: 事件路径归属与噪音过滤"]
        Core --> M7["FileMove: 冲突判定与同名防覆盖"]
        Core --> M8["Passcode*: 哈希 / 状态机 / 自动锁 / 本机身份"]
    end

    subgraph Layer2 ["第 2 层：数学几何与布局引擎 (Layout Engine)"]
        Layout["DeskIsleLayout / LayoutEngine.cs"]
        Layout --> L1["DP Column Balancing: 保序动态规划列均衡"]
        Layout --> L2["Column Placements: 三大对齐坐标计算"]
        Layout --> L3["SnappedPosition: 边缘磁吸与顶栏避让"]
        Layout --> L4["PartitionMetrics: 内容高度与字体标定"]
        Layout --> L5["PhysicalGeometryScale: 换分辨率等比换算"]
    end

    subgraph Layer3 ["第 3 层：操作系统原生呈现层 (Native Presentation)"]
        macOS["macOS Native: AppKit + SwiftUI"]
        Win["Windows Native: WPF + Win32 P/Invoke"]
        macOS --> S1["NSPanel + Non-Activating + Hit-Test 穿透"]
        macOS --> S2["FSEvents Stream + 3 节拍 mtime 轮询"]
        macOS --> S3["NSFilePromiseProvider 拖出 + QuickPreview"]
        Win --> W1["HWND_BOTTOM + WM_NCHITTEST 穿透"]
        Win --> W2["FileSystemWatcher 目录监听"]
        Win --> W3["DataObject FileDrop + DWM Mica/Acrylic"]
    end

    Layer1 --> Layer2
    Layer2 --> Layer3
```

### 2.2 领域模型与可测性

SwiftPM 的可执行 Target 无法被测试 Target 直接导入，所以纯计算业务全部下沉为两个静态库：
- [`DeskIsleCore`](mac/Sources/DeskIsleCore)：状态机、选择判据、文件类型、搜索打分、密码哈希与自动锁。
- [`DeskIsleLayout`](mac/Sources/DeskIsleLayout)：几何排列、DP 均衡分组、自适应尺寸标定、物理换算。

Windows 端为在 macOS / Linux CI 上也能跑测试，测试工程 [`DeskIsle.Tests`](windows/tests/DeskIsle.Tests/DeskIsle.Tests.csproj) 用标准 `net8.0`（非 `net8.0-windows`），通过 MSBuild 链接编译（`Compile Include … Link`）拉取与主工程同源的无 UI 核心类库。⚠️ 这是**链接编译不是项目引用**：新增纯逻辑源文件必须手动加 `<Compile Include=… Link=…/>`，否则主工程编译通过、测试工程却报 CS0246「找不到类型」。

### 2.3 环境与依赖

- **macOS**：13.0+（`Package.swift` 声明 `.macOS(.v13)`）、Xcode 15+ 命令行工具、Swift 5.9+，无外部依赖。
- **Windows**：10 1809+ / 11，.NET 8 SDK。
- **mac 开发机交叉测 Windows**：用户级 .NET 8 SDK（`~/.dotnet`）。

---

## 3. 不可回头的契约

**这一步要解决什么**：动手写窗口之前，先把两端必须一致的「重力常数」钉死。这些值一旦分叉，配置互导会静默错乱、对拍会假绿，所以每类常数两端各只有一处事实来源。

### 3.1 几何间距

- **屏幕外边距** `margin = 16`，**分区间距** `gap = 16`，**磁吸阈值** `snapThreshold = 16`（距目标边缘 16pt 内贴合，按住 Alt 跳过）——两端一致。
- **底部留白** `bottomInset` 默认 40（Windows 传已扣任务栏的 WorkArea，40 是额外留白）；**mac 传 `frame.height`（含 Dock）**，必须按屏换算真实遮挡：`frame.height − visibleBand.bottom + gap`（主屏 Dock 60pt ⇒ 76，副屏无遮挡 ⇒ 16）。否则最后一条被排进 Dock、系统夹窗但配置没改，视觉间距从 16 掉到几 pt，再点自适应还会整窗上移。
- **顶栏避让量**：顶栏完整高度 = `topInset(40) + 顶栏高(44) + 间隙(16)` = **100**；顶栏隐藏时 = 顶部边界（可视区顶 = 菜单栏下沿）+ 同样 16（主屏菜单栏 25 ⇒ 41，副屏 0 ⇒ 16）。隐藏态不能写死 24，否则顶部分区会钻进菜单栏 1pt。顶栏显隐时整屏分区一致平移新旧边距差（`LayoutEngine.topBarShift`），保持用户摆好的相对布局。

> ⚠️ `autoFitHeight` 只在**显示高度真的变了**时才夹 y（`LayoutEngine.adaptiveY`）；内容高度被最小高度顶住、算出来和当前一致时，双击底边不许产生位移。

### 3.2 相对屏坐标体系

分区坐标 `(x, y)` 相对**所属屏物理帧（`NSScreen.frame`）左上角**，Y 向下。`visibleFrame` 把菜单栏扣掉了，不能拿它的高度当纵向总长。归属写在稳定键 `screenKey`；`screenId` 只镜像这次开机的 `CGDirectDisplayID`，给还在读旧字段的一端用。用户把分区拖到另一块屏时才重算坐标并改写归属；启动、唤醒、插拔这些自动路径只搬窗口、不改归属。松手吸附只跟**同一块屏**上的分区比。

### 3.3 Schema v5 与键名收敛

macOS 是唯一规范写入端。下表是两端历史键名不同的设置项，Windows 端只读兼容；两端同名的（`maxColumns` / `topHeightOrder` / `partitionWidthMode` / `customPartitionWidth`）不在表内：

| 语义 | 规范键名（mac 写入） | Windows 历史兼容只读键 |
|---|---|---|
| 边缘磁吸 | `snapToEdges` | `edgeSnapping` |
| 折叠悬停展开 | `hoverPeekCollapsed` | `hoverPreview` |
| 全局显隐快捷键 | `globalShortcut` | `globalHotkey` |
| 全局搜索快捷键 | `searchShortcut` | `searchHotkey` |
| 布局锁定（按屏） | `lockedByScreen` | `isLayoutLocked` |
| 顶栏显隐（按屏） | `topBarByScreen` | `showTopBar` |
| 对齐模式（按屏） | `alignModeByScreen` | `alignMode` |

> ⚠️ 键名不一致最阴：能读能写、UI 看着正常，一导入就静默退回默认——改键名必须两端逐个 grep。

### 3.4 分区高度口径

尺寸常数不允许散落调用点，两端各只有一处实现（mac `DeskIsleLayout/PartitionMetrics`、Windows `Services/PartitionMetrics.cs`）。改视图侧 padding / 行高，必须回头同步这里的标定值：

| 语义 | 键名 / 函数 | 取值范围 | 说明 |
|---|---|---|---|
| 分区默认高度 | `defaultPartitionHeight` | `[140, 本屏可用高 − 60]` | 新建分区初始高度 |
| 分区最小高度 | `minPartitionHeight` | `[140, 本屏可用高 − 60]` | 自适应与拖边缩放下限；未显式设置时跟随默认高度 |
| 高度夹取 | `clampedPartitionHeight` / `ClampedPartitionHeight` | 同上 | 两个偏好共用一条口径，否则出现「最小 990 / 默认 5000」的矛盾 |
| 窗口高度 | `windowHeight` / `WindowHeight` | `clamp(标题栏44 + 内容, 下限, 可用高−60)` | 自适应只能用这一个口径 |

- 内外两个下限取较大值：渲染物理底线（mac 150 / Win 140）与用户偏好——用户只能抬下限，压不到 100。
- 拖边缩放下限跟随该设置（原来 mac 硬编码 64 / Win XAML `MinHeight=40`）；折叠态降回 44。
- **跨端布局差异（勿互抄）**：mac portal 有网格 / 列表两种真实布局，自适应按 `viewMode` 分派（`gridContentHeight` / `listContentHeight`，`listRowHeight=28`）；Windows 端**只有列表一种布局**（「网格」按钮只切换字形、不改 `ItemsPanel`），恒定用 `ListContentHeight`。mac 待办条目按实测字宽判定折行（半角 7.2 / 全角 12.9），Windows 待办是单行 `CharacterEllipsis` 截断，不做折行补偿。

### 3.5 字号与输入框样式

两端各只有一处字号事实来源，**禁止在调用点散落** `.system(size:)` / `FontSize="…"`：

| 语义 | mac 常量 | Windows 常量 | 值 |
|---|---|---|---|
| 标题带（顶栏品牌 / 分区标题、顶栏图标、标题栏图标、类型字形、徽标） | `DeskFont`（`PartitionPanel.swift`） | `DeskFont`（`Services/DeskFont.cs`） | 12.5 / 11.5 / 10 / 12.5 / 10 |
| 弹窗标题 / 标题图标 | `AppType.modalTitle` / `modalIcon` | `AppType.ModalTitle` / `ModalIcon` | 15 / 17 |
| 设置行标题 / 说明 / 元信息 | `AppType.rowTitle` / `hint` / `meta` | `AppType.RowTitle` / `Hint` / `Meta` | 13 / 11 / 10 |
| 表单输入框 | `FieldStyle`（`NoFocusRing.swift`） | `DeskField`（`DeskFont.cs`） | 13pt、内边距 8×5、圆角 6（Win 高 30） |
| 遮挡层（输入框 / 按钮 / 提示同号） | `AppType.gateFont` | `AppType.GateFont` | 11 |

- **内容层例外**：便签正文、待办行内编辑、文件列表与 7/8/9pt 小箭头图标不取上述常量——它们被高度计算依赖，改动会破坏自适应与三端对拍。
- **输入框只要光标**：mac `noFocusRing()` 把所有 `NSTextField.focusRingType` 置 `.none`（SwiftUI `.roundedBorder` 自绘高亮拦不住，故表单框改 `.plain` + 自绘圆角背景）；Windows `App.xaml` 隐式模板去掉 `IsKeyboardFocused` 蓝框。
- **WPF Padding 口径**：`TextBoxBase` 自身把 `Padding` 应用到内部 ScrollViewer，故 TextBox 模板不绑 `TemplateBinding Padding`；`PasswordBox` 不走 `TextBoxBase` 才显式绑，两端同绑会双重留白。

---

## 4. 让一块窗口浮在桌面上

**这一步要解决什么**：先造出「一块能贴在桌面上的无边框窗口」，把层级、穿透、拖动、缩放这些空间行为做对——这是所有分区类型的共同底座。

DeskIsle 的每块分区是一块无边框 `NSPanel`（Windows 为 WPF 窗口）。三类分区、密码遮挡、全局工具都建立在同一套空间窗口引擎上。

### 4.1 窗口层级与全屏让位

```text
屏幕显示纵深层级 (Z-Index)
 ┌──────────────────────────────────────────┐
 │  顶层：全局模态弹窗 / 系统菜单              │
 ├──────────────────────────────────────────┤
 │  高层：普通应用窗口 (Browser, IDE, Office) │
 ├──────────────────────────────────────────┤
 │  ★ 置顶浮岛 (.floating / HWND_TOPMOST)    │
 ├──────────────────────────────────────────┤
 │  ★ 悬停预览 (.hoverPeekLevel / HWND_TOP)  │ ← 仅低于置顶分区
 ├──────────────────────────────────────────┤
 │  ★ 未置顶浮岛 (DesktopIconLevel + 1)      │ ← 核心栖息层
 ├──────────────────────────────────────────┤
 │  底层：系统桌面图标 (Desktop Icons)        │
 ├──────────────────────────────────────────┤
 │  基底：系统壁纸 (Wallpaper)               │
 └──────────────────────────────────────────┘
```

- **未置顶**：`kCGDesktopIconWindowLevel + 1`（Windows `HWND_BOTTOM`），在桌面图标之上、普通窗口之下；全屏 Space 里让位。
- **点中分区**：升到普通窗口层盖住下面应用；失焦或点到浏览器 / 桌面时降回去。
- **置顶**：`.floating` + `[.canJoinAllSpaces, .fullScreenAuxiliary]`，跟进全屏 Space。

### 4.2 按可见形状穿透

本地与全局鼠标监视器一起裁决：光标落在圆角矩形内、或四角 16pt 缩放手柄上时，窗口才取消穿透；圆角切掉的四角（手柄区以外）以及没被压住的分区保持 `ignoresMouseEvents`，点击落到下面的浏览器或桌面。拖窗口、拖边期间窗口继续抓着鼠标。光标在所有窗口矩形之外时，不再逐个计算圆角。

### 4.3 8 向伸缩与边缘双击

- 4 条边框 + 4 个拐角均可平滑拖拽缩放，悬停显示系统拉伸光标；下限跟随「分区最小高度」设置。
- **双击底边**：触发内容高度自适应，只调高度、保留宽度。
- **双击右边缘**：只重置宽度、不改高度。「自适应宽高」整体已移除（外接屏按所在屏重算宽度会和用户拖好的宽度打架）。
- **双击标题文字**：进入行内重命名（最多 10 字符）；双击标题栏中部空白则折叠 / 展开。

### 4.4 磁吸与顶栏避让

- 自由拖拽时距屏幕边缘或**同一块屏上**相邻分区 16pt 内吸附。另一块屏的窗口换算进当前屏坐标后会靠得很近，不能拿来吸。
- 靠近顶栏下沿时计入顶栏完整高度 100pt（隐藏时为「顶部边界 + 16」），不与顶栏重叠。
- 按住 Option / Alt 临时跳过吸附，做像素级摆放。

### 4.5 平滑折叠与悬停预览

- **0.28 秒 Ease-In-Out**：双击折叠按钮，窗口高度 0.28s 内平滑收敛为 44pt 胶囊条（mac `easeInOutCubic` / Windows `CubicEase EaseInOut`）。
- **悬停预览**：悬停已折叠分区标题栏立即展开、移开自动收拢，无延时。项目里唯一的 0.45s 延时只作用于「拖拽到标题栏」的 spring-load 展开，是另一条代码路径。
- **预览期间的层级**：展开的分区临时抬到「仅低于置顶分区」的展示层（mac `.hoverPeekLevel` = normal+1，Windows `HWND_TOP` 且 `SWP_NOACTIVATE`），因此预览内容压在其它未置顶分区之上、仍被置顶分区盖住；抬层不抢焦点、不改选区。移开后恢复原层级：若该分区正是点击选中的那块则留在普通层，否则降回桌面层。

### 4.6 全链路锁定

点击锁形按钮或按屏锁定时，拦截**拖动、缩放、双击自适应、折叠、删除**等所有改变布局的操作，并弹优雅 Toast 防误触。

### 4.7 自适应契约

| 入口 | 宽度 | 折叠态 |
|---|---|---|
| 双击底边 | 保留（只调高度） | 展开 |
| 设置面板「按内容自适应高度」 | 保留 | 展开 |
| 「所有分区自适应高度」批量菜单 | 保留 | **保持折叠** |
| 切换网格 ⇄ 列表后自动重算 | 保留 | **保持折叠** |
| 分区设置面板保存（未手动改高度时） | 保留 | **保持折叠** |

- **折叠判据**：只有用户显式点自适应的入口才展开折叠分区；批量 / 隐式触发保持折叠，只更新存储的展开高度。
- 位置夹取始终按**实际显示高度**（折叠 = 44pt）。高度变化会把 `x/y` 收进本屏工作区；高度没变则不位移。

> **怎么验证**：层级 / 穿透 / 吸附靠 `tools/probe` 的按窗口 ID 截图 + 合成点击实测；自适应高度公式由 `PartitionMetrics` 单测钉住，双击底边的前后 frame 用探针读回比对。

---

## 5. 映射文件夹

**这一步要解决什么**：把真实磁盘目录变成高性能交互窗口——内容随磁盘变化实时更新、键盘可达、文件可原生拖拽。

### 5.1 实时文件系统监控

- **主通道 FSEvents**：为每个映射根目录建一条 `FileEvents` 流。两道过滤防底层高频 IO 拖垮 UI：① `PathOwnership.affectsListing` 只认当前浏览目录层级内的事件；② 0.2 秒防抖把密集事件合为一次批量刷新。
- **兜底 mtime 轮询**：网络挂载盘 / 不支持 FSEvents 的介质自动降级，周期双档自适应：

  | 状态 | 快速探测（增删改名） | 低频指纹（内容/大小） |
  |---|---|---|
  | FSEvents 流健康 | 10s | 120s |
  | 流未建立（纯轮询回退） | 2s | 30s |

  流健康时用 10s 而非 2s：FSEvents 已在 0.15s 内投递，2s 轮询纯属重复唤醒。护栏：相邻指纹计算最小间隔 25s、目录超 500 项放弃指纹。

### 5.2 键盘即时跳转 (Type-to-Select)

聚焦分区后直接打字定位：输入 `d` 跳到以 `d` 开头的文件，0.85 秒内接着输入 `o` 累加前缀匹配 `document`；连敲同一字母（如 `ddd`）在所有 `d` 开头文件间循环。方向键按容器实时物理像素宽度算出实际列数，在二维网格与一维列表里做几何跳转。

```mermaid
stateDiagram-v2
    [*] --> Idle: 等待用户键盘输入
    Idle --> SingleChar: 敲击单个字符 'a'
    SingleChar --> PrefixMatch: 0.85s 内敲击不同字符 'b' (前缀="ab")
    SingleChar --> CycleRepeat: 0.85s 内重复敲击相同字符 'a'
    CycleRepeat --> CycleRepeat: 循环跳转到下一个匹配项
    PrefixMatch --> Idle: 超过 0.85s 超时重置
    SingleChar --> Idle: 超过 0.85s 超时重置
```

### 5.3 选区与文件操作

- 单击选中、⌘/Ctrl 多选、⇧ 区间、点空白清空；**选区只活在当前分区**，点到别处清掉（`FileSelectionScope.shouldClear`）。
- `⌘C` / `⌘X` / `⌘V`、`⌘⌫` 移废纸篓、`↩`/`F2` 行内重命名、空格预览。
- **双剪贴板**：`⌘C` 双写进程内 `FileClipboard` + 系统 `NSPasteboard`（可贴到访达等应用）；`⌘X` 只写进程内（系统剪贴板无「剪切文件」语义，跨应用只会得到副本）。剪切后粘贴完成立即销毁。

### 5.4 解压与快速预览

- 双击图片调内置无损浮层，双击文件夹就地展开面包屑，双击常规文件交系统默认程序。
- 内置原生解压支持 `zip`/`tar`/`gz`/`tgz`：解压前探测包内结构，散落无根目录时**自动创建同名文件夹包裹**，杜绝桌面散落。QuickPreview 顶部提供「解压缩到当前目录」按钮。
- QuickPreview 用 `.nonactivatingPanel`，不强抢 Key 焦点，关闭后平滑淡出，不打乱置顶层级。

### 5.5 原生拖拽与冲突处理

- **拖出**：mac `NSFilePromiseProvider` / Windows `DataObject(FileDrop)` 发出真实文件引用，系统裁决同卷移动 / 跨卷复制。
- **拖入**：悬停子文件夹时**仅高亮该子条目**，整区边框高亮熄灭，杜绝误拖进深层目录。
- **同名三选一**：保留两者（加 ` 2`/` 3`）/ 替换 / 停止。

---

## 6. 待办清单

**这一步要解决什么**：一个高频碎片化任务的捕获区，回车即录、完成度可见、到期日可选，且高度随内容精准自适应。

- **回车新建**：顶部输入栏回车添加，优先级高 / 中 / 低，点行尾圆点切换。
- **可选到期日**：右键「设置日期」标今天 / 明天或日历选一天，行上出现短标签（今天 / 明天 / 昨天 / `月/日`），点标签可改。没写日期的旧条目不变，也不进「今天」。
- **今天**：筛选只留未完成里「今天到期」和「已过期」的条目。
- **完成徽章**：标题栏 `完成数/总数`；有未完成过期项变红，全部完成变翡翠绿胶囊药丸。
- **精准高度自适应**：双击底边或点设置面板按钮时按 `标题栏44 + 输入栏 + 项数×行高 + 内边距` 算精确尺寸（只调高度）。长条目是否折行按**实测字宽**判定（mac 半角 7.2 / 全角 12.9）——早年按「字符数 ÷ 13」估算，英文条目会被误判折行、每条多算 16pt。
- **文件拖入**：外部文件拖进待办分区，自动提取文件名创建关联条目。

---

## 7. 随手便签

**这一步要解决什么**：一块像实体便签贴在桌面的纯文本区，随手记录、链接可达、右键操作全中文。

- **排版标定**：系统原生排版引擎算文字边界（macOS 13pt 系统字体、行高 16pt、字宽 7.2pt；Windows Segoe UI 行高 16px）。
- **链接识别**：自动识别 URL 与 IPv4（含端口），高亮下划线，按住修饰键点击直达浏览器 / 终端。⚠️ 分区被密码遮挡期间会清掉 `.link` 属性并关自动检测，光标扫过不再弹 `http://IP` 悬浮提示（AppKit 层 toolTip 会穿透 SwiftUI 禁交互，等于泄露遮挡内容）；解除遮挡后恢复。
- **全中文右键菜单**：重写 `NotesTextView` 右键逻辑——📋 拷贝全文、🗑️ 清空（二次确认）、💾 导出 TXT。

---

## 8. 分区密码遮挡

**这一步要解决什么**：给单个分区加一道「防旁人窥屏」的遮挡。**它是遮挡，不是加密**——4 位 PIN 只有一万种组合；目的是别人扫一眼屏幕看不到内容，不是抵御有决心的攻击者。

### 8.1 设置与遮挡行为

- 分区设置里设 4 位数字密码，**点「设置」成功后立即遮挡**，不留在解锁态。内容区整体虚化，只剩中央一个输入框（手掌图标 + 「查看内容」按钮 + 「重设密码」）；标题栏保持清晰，分区仍可从标题栏拖动。
- 遮挡层文案刻意不用「解锁」——标题栏最左侧的「锁定 / 解锁该分区」是**位置锁**，与内容遮挡是两套机制。
- 密码只存带盐 PBKDF2-HMAC-SHA256 哈希（`v1$iterations$salt$hash`，配置不含明文）；解锁态是内存态，每次启动重新锁定。连续输错 5 次起递增锁定（30s 翻倍，封顶 1 小时）。
- mac `PasscodeState.lock(id:)` / Windows `PasscodeState.Lock(id)` 同源；两端的哈希算法、向量、锁定策略经跨端对拍逐点一致。

### 8.2 忘记密码与重设

点遮挡层「重设密码」：本机钥匙串 / DPAPI 记录存在即视为当前账户已确认，直接进入重设；不存在则走系统身份确认（mac Touch ID / 登录密码，Windows 当前账户密码）。重设写新哈希、覆盖本机记录并保持遮挡；恢复记录不写配置、不跨端。

### 8.3 手动上锁与自动上锁

- **手动上锁**：设了密码的分区标题栏（位置锁左侧第一枚）多一枚手掌按钮，点一下立即丢弃本会话解锁态、重新遮挡；与位置锁独立，位置锁定时依然可点。手掌按钮随实时遮挡态高亮（遮挡中橙色、查看后普通色）。
- **自动上锁**：整机无键鼠输入超过设定时长（可选关闭 / 2 / 3 / 5 分钟，默认 2）重新遮挡；系统锁屏 / 睡眠无条件立即遮挡，不受该开关影响。计时以整机最后输入为准（mac `CGEventSource` / Windows `GetLastInputInfo`），在别的 app 打字不会误锁便签。

### 8.4 移除密码与输入限制

- **移除**：设置面板「校验并移除」必须先输入当前 4 位 PIN，走 `verify`（输错计入失败次数与递增锁定），通过才删哈希 + 本机记录 + 会话态——没有无校验的裸移除入口。
- **输入限制**：所有 PIN 输入框（遮挡层 / 重设 / 设置 / 移除校验）原生硬限 4 位数字——mac `PinField` 在 NSTextView 层拦粘贴与超长，Windows `MaxLength=4`，敲不进第 5 位。
- **字号与聚焦**：遮挡层输入框、按钮、提示文字两端统一 11pt（`AppType.gateFont` / `AppType.GateFont`），设置面板 PIN 框仍取表单框 13pt；输入框点进去只显示闪烁光标（无焦点外圈），并轮询等非激活面板真正成为 key 后再聚焦，从分区外点进来也能亮（见 [§15 坑 5](#15-避坑录设计与事故复盘)）。

### 8.5 遮挡态的边界

锁定分区的内容不进全局搜索、不接受拖入，读屏软件也读不到。

> **怎么验证**：输入 0603 / 1234 后光标停在末尾、「查看内容」按钮激活靠合成点击 + 截图实测；PBKDF2 向量与自动锁档位走跨端对拍的 `logic/passcode` / `logic/passcodeAutoLock` 场景。

---

## 9. 布局算法：把窗口摆整齐

**这一步要解决什么**：用户点一下对齐按钮，几十块高低不一的分区要摆得整齐、可预测、两端逐坐标一致。这是整个项目数学含量最高的一块。

算法位于 [`DeskIsleLayout`](mac/Sources/DeskIsleLayout) 与 Windows `Services/LayoutEngine.cs`。

### 9.1 三大对齐模式

| 模式 | 名称 | 排布特征 | 入口 |
|---|---|---|---|
| `top` | 顶部横向排序 | 列优先、严格高度均衡降序、宽度内尽量多列 | 顶栏对齐按钮 |
| `left` | 左侧纵向对齐 | 严格贴左、**逐列 first-fit 填满**（塞不下的跳过留给下一列）⇒ 列序 = 填充顺序，最靠边那列最满 | 顶栏对齐按钮 |
| `right` | 右侧纵向对齐 | `left` 的严格几何镜像，最右列最满，逐列向左推进 | 顶栏对齐按钮 |

> **「填满」= first-fit，不是 next-fit**。next-fit「遇到塞不下就立刻换列」会把后面更矮、本来塞得下的分区白白留给下一列。用户真实配置（随手便签 675 / work 388 / myself 240，可用高 940）：
>
> | 算法 | 分组 | 结果 |
> |---|---|---|
> | next-fit（旧） | `[675]` / `[388, 240]` | 第一列只有便签，myself 被白白留给第二列 |
> | **first-fit（现）** | **`[675, 240]` / `[388]`** | `675+16+240 = 931 ≤ 940`，第一列便签 + myself |
>
> 连带收益：列数不增反减、每列更满（12 分区从 5 列 `[716,932,782,692,240]` 收敛到 4 列 `[932,912,812,722]`）。⚠️ first-fit 分组**不连续**（第一列可能是 `[0,2,5]`），这也是读序必须取配置顺序的原因。

> **「依次填满」与「最高列靠边」数学上互斥**：first-fit 填满每列，代价是列高不保证单调；按列高降序重排能让列高单调，代价是列序与填充顺序脱钩、「看起来没填满」。当前采用前者：`left`/`right` 不传 `sortColumnsByHeight`，`top` 保留降序摆开。

### 9.2 保序列均衡的 DP

`top` 模式在高度参差时容易「末列饿死」或列高剧烈波动，用动态规划求字典序三元组最优分组：

```text
cost(P) = (极差 Range, 方向违例 Direction Violations, 高度平方和 Sum of Squares)
```

1. **定列数**：`top` 取 `min(分区数, maxColumns)` 并以 `minimumFeasibleColumnCount(availH)` 向上顶起（超限加列），再校验总宽向下夹紧；`left`/`right` 不指定列数，用 first-fit 逐列填满（实际列数可能少于 `minimumFeasibleColumnCount`——那不是 bug，first-fit 允许跨过塞不下的去捡更矮的）。
2. **状态设计**：DP 状态 `(列数 k, 本组起点 i, 本组终点 j)` 才能算准极差与方向违例，$O(k \cdot n^3)$ 求最优。
3. **降序摆开**：仅 `top` 分组后按列高从高到矮排布成阶梯；`left`/`right` 不做，否则「列序 = 填充顺序」失效。

```text
真实 7 分区列高对比 (316,150,150,150,314,428,610)
  贪心顺序分组 (极差 366): | 1042 | 1092 | 836 | 726 | 776 |
  DP 均衡分组 (极差 294): | 610 | 480 | 428 | 316 | 316 |  ← 严格无断层阶梯
```

### 9.3 镜像反射与读序解耦

> ⚠️ **数学互斥定理**：严格左右镜像反射必然导致右侧对齐的物理高度自左向右递增；强行要求右侧也「自左向右递减」就得解两套 DP 分组，彻底破坏镜像对称。

DeskIsle 确立**保镜像原则**：`right` 严格定义为 `left` 的几何反射 $X_{right} = W_{screen} - X_{left} - W$。

**读序解耦法则**：三种模式一律以「配置存储顺序」为读序，与当前几何位置无关。原因两层：① `top` 按列高降序摆开后，列的空间左右序 ≠ 读序；② `left`/`right` 的 first-fit 分组不连续，按几何位置读回的序列 ≠ 配置顺序，左右还不一样。若按几何读回，连点同一个按钮会越排越歪。代价是手动拖动造成的视觉顺序不再影响自动分组——正是「不被上一次排布牵着走」的代价。有测试正面钉住：`testColumnModesDoNotReadOrderFromGeometry` 断言几何读回 ≠ 配置顺序。

> **怎么验证**：`bash scripts/crosscheck/run.sh` 跑 16 个排版场景，mac 真实 `LayoutEngine` 与 Windows `LayoutEngine.cs` 逐行直译逐坐标比对；改任一端都要同步 `csharp-crosscheck.py`，否则「对拍通过」只是比那份直译的幻觉。

---

## 10. 多屏与坐标系

**这一步要解决什么**：桌面常有外接屏，分辨率会切换、显示器会插拔、主机会休眠唤醒。分区必须在这些事件后仍待在正确的屏、保持物理尺寸，且用户只看到最终适配结果。

### 10.1 稳定屏标识与归属

- 落盘归属是 `screenKey`（`uuid:` + EDID 派生 UUID），`screenId` 只是本次开机的数字，不能跨重启认屏。
- 归属屏暂时不在线（登录早期未枚举、被拔掉）时窗口临时寄放在别的屏上，**配置里的归属和坐标不改**，屏回来再按配置搬回去。
- `createdScreenKey` 记录创建屏：`screenKey` 可被用户拖动改写，`createdScreenKey` 只在标题栏拖到另一块屏时同步；新屏刚插上时若多名分区被系统批量挪过去且与创建屏不符，回滚到创建屏。

### 10.2 换分辨率：按物理毫米等比换算

同一块屏换缩放分辨率，按「玻璃上物理毫米不变」等比换算所有分区的 `x/y/width/height`，含用户拖出的自定义宽度（否则物理尺寸缩水）。`isCustomWidth` 只挡旧的「档位重映射」，不挡这道等比换算。

**两条换档路径分开**，消除「先按系统适配宽高、再跳到物理宽高」的可见过渡：
- **用户主动换分辨率 / 插拔**：一步换算 + 摆窗到位，只看到最终结果。mac 走 `CGDisplayCopyDisplayMode` / `CGDisplayBounds` 的**即时**档位（实测 `didChangeScreenParameters` 到达时已是新值），换算后立刻把 `stableScreenFrames` / `logicalSizeByScreen` 推进到新档位，否则下一次 heal 会二次换算（361→271→203）。Windows 的 `DisplaySettingsChanged` 在变更后才发，`AllScreens()` 读到即新值，直接换算即可。
- **休眠唤醒**：frame 先报 EDID 握手中间态（两端 1.0~1.8s），走 `ScreenFrameSettler` 的「连续两帧一致」稳定确认（mac 0.35s debounce + 2s 再观察 / Win 2s 定时器），避免中间态被当最终值把尺寸永久改坏。两端靠 `wakeSettlePending`（Win `_wakeSettlePending`）区分。

### 10.3 Schema 演进与换屏一致性

配置结构当前是 Schema v5，迁移细节见 [§12.2](#122-schema-v5-幂等迁移)。屏幕还没枚举齐时 v4 迁移**不抬版本号**，下次启动或屏幕变化再试，避免把外接屏分区永久记到内置屏。两端 `logicalSizeByScreen` 按屏记基线，尺寸换算同源 `PhysicalGeometryScale`。

---

## 11. 全局工具

**这一步要解决什么**：分区造好之后，需要一条统一的「中枢」来新建、搜索、排版、显隐，且每块显示器各管各的。

### 11.1 自适应胶囊顶栏

每块显示器顶部独立悬挂一条胶囊导航条，随按钮增减自适应宽度，提供新建分区、全局搜索、排版对齐、显隐切换与设置入口。顶栏显隐键按屏存（`topBarByScreen`），显隐时整屏分区一致平移。

### 11.2 五档模糊全局搜索

全局热键 `⌥⌘F`（Win `Alt+F`）调起统一搜索窗口，一次查询并发检索所有映射文件夹文件、待办与便签，五档打分：

```text
1. 绝对精确匹配 (Exact)      2. 单词前缀匹配 (Prefix)
3. 连续子串匹配 (Substring)  4. 紧凑子序列匹配 (Tight Subsequence)
5. 宽松子序列匹配 (Loose Subsequence)
```

命中后可一键打开、在访达中显示或定位并高亮闪烁目标浮岛。密码遮挡分区自动排除。

### 11.3 屏幕感知命名预设

把某块屏上所有分区的相对坐标、尺寸与排列模式存为命名快照（如「沉浸编程模式」），多套快照一键平滑还原。

---

## 12. 配置容灾与 Schema 迁移

**这一步要解决什么**：这是常驻桌面、承载用户真实文件的底层管家，配置损坏或迁移出错会直接让用户「桌面上的东西不见了」，所以数据安全按最高优先级设计。

### 12.1 三级容灾

```mermaid
flowchart LR
    A["配置变更请求"] --> B["写入临时文件 .tmp"]
    B --> C["原子重命名替换 config.json"]
    C --> D["同步更新 config.json.bak 副本"]
    C --> E["历史滚动快照 history/ 留存"]
    E --> F["一分钟频次节流门控"]
    F --> G["最多滚动保留 20 份快照"]
```

- **原子重命名**：先全量写临时文件再 `rename` 覆盖，防半截 JSON。
- **备份 `.bak`**：主文件解析失败时自动切到备份还原。
- **20 份滚动快照**：设置面板可一键还原任意历史版本。

配置写在 `~/Library/Application Support/deskisle/config.json`（Win `%APPDATA%\DeskIsle\`）。

### 12.2 Schema v5 幂等迁移

`schemaVersion` 当前为 5（`Config.currentSchemaVersion`），新增字段均可选。屏幕未枚举齐时不抬版本，下次再试。

- `v1 → v2`：登记版本号；按屏字段可选，表空时回退旧全局键。
- `v2 → v3`：可选 `layoutPresets`，没有预设不写空数组。
- `v3 → v4`：屏标识改稳定键 `screenKey`；旧数字键按坐标贴合哪块屏换算，拿不准留到下次；拿不到硬件 UUID 退回 `dev:` + 运行时 ID（这一档仍会漂）。
- `v4 → v5`：增加 `createdScreenKey`，缺字段时从当前 `screenKey` 种子补齐（幂等，不覆盖已有值）。

Windows 端对 v4/v5 **只读兼容、不自行抬版本**：`PartitionModel` 用 `[JsonExtensionData]` 透传 `createdScreenKey`。Win 的 `CurrentSchemaVersion` 刻意停在 3——若把只有数字 `screenId` 的 v3 配置标成 v5，Mac 会跳过 `v3→v4`，归属永久停在数字 ID。

---

## 13. 功能对齐矩阵速查

**怎么用**：查某个功能两端是否都有、契约口径是什么。✅ 表示已实现；mac 是基线，Windows 对齐。

| 模块 | 能力项 | mac | Win | 契约与对齐规范 |
|---|---|:---:|:---:|---|
| **核心分区** | 映射文件夹 | ✅ | ✅ | 真实目录映射、面包屑、网格/列表 |
| | 待办清单 | ✅ | ✅ | 回车新建、优先级、可选到期日与「今天」、过期徽章变红、文件拖入 |
| | 随手便签 | ✅ | ✅ | 纯文本、URL/IPv4 高亮、全中文右键、导出 TXT |
| **文件交互** | 键盘即时跳转 | ✅ | ✅ | 前缀累积、同键循环、二维方向键导航 |
| | 原生拖出 / 拖入 | ✅ | ✅ | 真实文件引用；子文件夹高亮互斥、同名三选一 |
| | 归档快速解压 | ✅ | ✅ | ZIP/TAR/GZ/TGZ，单根目录检测防散落 |
| | 快速预览 | ✅ | ✅ | 空格/双击图片浮层，不抢 Key 焦点 |
| **窗口空间** | 8 向伸缩与自适应高度 | ✅ | ✅ | 下限跟随最小高度，双击底边自适应，夹回本屏 |
| | 默认 / 最小高度偏好 | ✅ | ✅ | 同键名、共用夹取口径，最小未设时跟随默认 |
| | 自适应折叠策略 | ✅ | ✅ | 仅显式入口展开折叠，批量/隐式保持折叠 |
| | 桌面穿透与分级层级 | ✅ | ✅ | 底层穿透、全屏让位、置顶切换 |
| | 边缘磁吸与顶栏避让 | ✅ | ✅ | 16pt 吸附同屏边缘与相邻分区 |
| | 折叠动画与悬停预览 | ✅ | ✅ | 0.28s Ease-In-Out，悬停展开 |
| | 全链路防误触锁定 | ✅ | ✅ | 锁定拖动/缩放/重命名，拦截并 Toast |
| **多显示器** | 按屏独立管理 | ✅ | ✅ | 独立顶栏/显隐/对齐模式，热插拔感知 |
| | 相对屏坐标体系 | ✅ | ✅ | 相对物理帧左上角；`screenKey` 为准，`screenId` 当次镜像 |
| | 换缩放档位换算 | ✅ | ✅ | 同源 `PhysicalGeometryScale` 按物理毫米等比换算含自定义宽度 |
| **全局工具** | 顶端灵动中枢 | ✅ | ✅ | 胶囊自适应宽度，按屏挂载 |
| | 全局搜索 | ✅ | ✅ | 五档模糊打分，遮挡分区自动排除 |
| | 分区密码遮挡 | ✅ | ✅ | 4 位 PIN 虚化、PBKDF2 哈希同向量、空闲自动锁、锁屏/睡眠立即锁、递增锁定、本机身份重设、遮挡不进搜索 |
| | 命名布局预设 | ✅ | ✅ | 按屏存位置尺寸快照，一键还原 |
| **数据安全** | 原子落盘与 `.bak` | ✅ | ✅ | 临时覆写 + 备份双重保障 |
| | 20 份滚动快照 | ✅ | ✅ | 节流门控，一键回滚 |
| | Schema 幂等迁移 | ✅ v5 | 只读兼容 | Mac 写 `screenKey`/`createdScreenKey`，屏幕未齐不抬版本 |

### 13.1 全局快捷键

| 操作 | macOS | Windows | 说明 |
|---|---|---|---|
| 显示 / 隐藏分区 | `⌘ + ⌥ + D` | `Alt + D` | 独立槽位，可重新录入 |
| 全局快速搜索 | `⌘ + ⌥ + F` | `Alt + F` | 跨分区五档模糊搜索 |

> ⚠️ 裸功能键只有 F1–F12 允许不带修饰键。macOS 功能键码**不连续**（F3=99 插在 F7/F8 之间，F1/F2/F4 在 118+），判定必须按 `kVK_*` 逐个枚举，表收拢在 `DeskIsleCore.FunctionKeys`。

### 13.2 分区内快捷键（焦点在文件列表、不在输入框）

| 快捷键 | 功能 | 说明 |
|---|---|---|
| `⌘A` / `Ctrl+A` | 全选 | 选中当前目录所有项 |
| `Esc` | 清空选择 | 仅在有选中时拦截 |
| `⌘C` / `Ctrl+C` | 复制 | 双写进程内 + 系统剪贴板 |
| `⌘X` / `Ctrl+X` | 剪切 | 仅分区内可用，粘贴成功即销毁 |
| `⌘V` / `Ctrl+V` | 粘贴 | 遇同名弹三选一 |
| `⌘⌫` / `Delete` | 移入废纸篓 | 走系统回收站 |
| `↩` 或 `F2` | 重命名 | 仅选中单项，行内编辑 |
| `空格` | 快速预览 | 图片或压缩包解压浮层 |
| 方向键 / 任意字母 | 网格导航 / 即时跳转 | 几何跳转 / 0.85s 前缀累积 |

> ⚠️ 上表只描述**文件列表**语境。焦点在便签 / 搜索框时，`⌘C/X/V/A/Z` 由 AppKit 标准编辑命令处理，写系统剪贴板；判据是 `FileOperations.isTextInputActive`。这条通道依赖 `MainMenu.swift`——删掉它，无边框面板上的文字复制会静默失效（详见 [§15「没建主菜单」](#15-避坑录设计与事故复盘)）。文件复制/粘贴**不要**挂到菜单上，否则「有时复制文件、有时复制文字」取决于焦点。

### 13.3 鼠标手势

| 手势 | 位置 | 行为 |
|---|---|---|
| 按住拖动 | 仅标题栏 44pt | 移动分区（3pt 阈值） |
| 双击文字 | 标题文字 | 行内重命名（≤10 字符） |
| 双击按钮 | 折叠按钮 | 0.28s 收缩至 44pt 或展开 |
| 鼠标悬停 | 已折叠标题栏 | 临时展开预览 |
| 双击边界 | 底边 | 内容高度自适应，保留宽度，折叠态展开 |
| 边缘拉伸 | 4 边 / 4 角 | 8 向缩放 |
| 拖拽时按住 Option/Alt | 拖动中的分区 | 临时屏蔽吸附 |
| 右键空白 | 文件夹底板 | 新建文件夹、粘贴、全选、访达中打开、刷新 |
| 右键便签内 | 便签文本视图 | 拷贝全文、清空、导出 TXT |

---

## 14. 构建测试与部署

**这一步要解决什么**：把源码变成能跑的 app，并用自动化把「双端算法一致」「二进制真的更新了」钉住。

### 14.1 macOS 构建、测试与部署

```bash
cd mac

# 0. ⚠️ 必做：SwiftPM 按 mtime 判重编，不改 mtime 会「0.3s 假成功」一行没编
touch Sources/*/*.swift Tests/*/*.swift

# 1. 编译 + 测试：必须前台 + --disable-sandbox（编译 file-delete 会被安全策略拦）
swift build --disable-sandbox
swift test --disable-sandbox

# 2. 本地打包 + 替换运行中的 app（日常部署唯一入口）
bash deploy-local.sh
```

> [!NOTE]
> `mac/deploy-local.sh` 是**本机打包并替换的唯一入口**：touch → `build-app.sh` → 产物校验 → 备份旧 app 到 `~/Documents/DeskIsle.app.backup-<stamp>` → SIGTERM 旧进程 → 移走旧 app → `cp -a` → `codesign --verify` → `open` → libproc 复核新 PID。默认 ad-hoc 签名；要保住辅助功能授权可传 `DESKISLE_SIGN_IDENTITY="DeskIsle Dev"`，或先在钥匙串建一张名为 `DeskIsle` 的证书。
>
> `build-app.sh` 只打包、不替换；字节级验收用 `DESKISLE_EXPECT_PRESENT` / `DESKISLE_EXPECT_ABSENT`（中文串须 >20 字节，短串会被编译器内联、断言必然 0 命中）。判新二进制靠 `ps` 不可用时走 ctypes `libproc`（flavor 必须 `PROC_PIDTBSDINFO = 3`，结构内 pid 须等于传入 pid 才采信）。界面实测按窗口 ID 截图（`CGWindowListCopyWindowInfo` → `screencapture -l`）；Retina 2x 下图片像素 ÷2 才是逻辑点。

### 14.2 Windows 跨平台编译与测试

```bash
export DOTNET_ROOT="$HOME/.dotnet"
export PATH="$HOME/.dotnet:$PATH"
dotnet build windows/DeskIsle.sln -v minimal
dotnet test windows/tests/DeskIsle.Tests/DeskIsle.Tests.csproj
```

Windows 物理机可直接 `windows\build.bat`，产物在 `windows\dist\DeskIsle\DeskIsle.exe`。

### 14.3 跨端对拍

```bash
bash scripts/crosscheck/run.sh
```

1. 跑 macOS 真实实现 Target `CrosscheckDump`，输出 **23 个场景** JSON：**16 个排版场景**（4 组初值 × 模式，`top` 另覆盖 `leftToRight`/`rightToLeft`）+ **7 个同源纯逻辑场景**（顶栏平移、帧稳定 2、到期日、物理缩放、密码哈希、自动锁档位）。
2. 跑 Windows `LayoutEngine.cs` 的逐行直译 Python 脚本，生成对应 JSON。
3. 逐点比对：排版场景比坐标 / 列高 / 分组，纯逻辑比整个 `result` 对象。

> ⚠️ 改了 Windows 实现必须同步 `csharp-crosscheck.py`——对拍比的是那份直译而非磁盘上的 C#，忘了同步就得到假绿。

---

## 15. 避坑录：设计与事故复盘

**怎么用**：这里收拢「曾经怎么做、为什么改掉」的历史注记和已下线功能。正文讲当前口径，这里讲它们是怎么来的——改代码前先看一眼，避免重蹈覆辙。

### 15.1 工程踩坑（按发生顺序）

**坑 1：窗口整窗拖动与内部条目拖出的死锁**
- 现象：开 `isMovableByWindowBackground = true` 后拖列表里的文件，窗口跟着飞、文件拖不出。
- 根因：系统窗口管理器的背景拖动判定优先级高于 SwiftUI/WPF 内部鼠标处理。
- 治理：强制 `false`，仅顶部 44pt 标题栏（扣除按钮区）允许拖动，3pt 位移阈值防手抖误判。

**坑 2：AppKit 倒置坐标系与全局鼠标监视器漂移**
- 现象：多屏复杂排列时穿透判定严重偏移。
- 根因：AppKit 以主屏左下角为原点、Y 向上，`CGDisplayBounds` / 全局鼠标事件以左上角为原点、Y 向下。
- 治理：在 `PartitionPanel.swift` 统一坐标转换流水线，命中测试与磁吸都在归一化局部坐标里做。

**坑 3：系统访达剪贴板互串**
- 现象：早期为「避免污染」彻底不写系统剪贴板，用户 `⌘C` 后到访达 `⌘V` 空空如也，看着像快捷键坏了。
- 治理：`⌘C` 双写，`⌘X` 只写进程内（系统剪贴板无「剪切文件」语义，写过去用户拿到的是副本，会造成原件+副本并存，更难收拾）。已知取舍：`NSPasteboard.clearContents()` 会覆盖此前复制的文字，与访达行为一致，且已用「仅复制非空路径才写」避免空操作清剪贴板。

**坑 4：拖拽文件误入子文件夹**
- 现象：本想拖进当前目录，划过子文件夹松手，文件钻进深层目录像「离奇丢失」。
- 治理：严格互斥的高亮状态机——悬停子条目时只高亮它、整区边框熄灭，松手 Toast 显示完整落点。

**坑 5：非激活面板输入框点不出光标**
- 现象：设密码后点遮挡层「输入密码」框无光标、打字不进；窗口已是 key 时再点又正常。
- 根因：分区是 `.nonactivatingPanel`，焦点靠点击时显式 `makeKey`，而 `NSApp.activate` 异步、同步 `makeFirstResponder` 那一刻窗口往往还不是 key。
- 治理：移植便签 `TodoEditTextField.tryFocus()` 的做法——分拍轮询等 `isKeyWindow` 真为真（≤8 拍）再聚焦，`mouseDown` 也走同一兜底。

**坑 6：双击底边导致分区上移、贴 Dock、间距失守**
- 现象：双击待办底边后整窗上移、与上方便签间距小于 16、底部贴死 Dock。
- 根因：两套底边口径——`align` 传 `frame.height`（含 Dock）却用固定 `bottomInset=40`，`autoFitHeight` 用可视底边算，差 60pt。第二列被排进 Dock、系统夹窗但配置没改，再点自适应按坏配置夹到更上。
- 治理：mac 对齐按屏传真实遮挡（`frame.height − visibleBand.bottom + gap`）；新增纯函数 `LayoutEngine.adaptiveY`，只有显示高度真变了才夹 y。Windows 传已扣任务栏的工作区，无此问题。

**坑 7：字号与输入框样式散落**
- 现象：同一语义散落成 9/9.5/10/10.5/11/12 多种写法，设置行标题 mac 13 / Win 12、弹窗标题 mac 15 / Win 14；输入框焦点有一圈选中标识。
- 治理：抽出 `AppType` / `FieldStyle` / `DeskField` / `DeskFont` 同源常量，遮挡层三处统一 11pt，所有输入框关焦点外圈只留光标。

**坑 8：悬停展开的内容被其它分区盖住**
- 现象：折叠的随手便签鼠标悬停会展开，但不点击时展开内容沉到其它分区之下；只有点一下才会浮上来。
- 根因：hover peek 只改窗口高度、不改层级。被点过的分区已升到 `.normal`，预览分区仍留在桌面层。
- 治理：悬停时抬到独立展示层（mac normal+1 / Win `HWND_TOP`+`SWP_NOACTIVATE`），仍低于置顶分区；移开按「是否是点击选中的那块」恢复到普通层或桌面层。抬层不 makeKey，不抢焦点。

### 15.2 已下线功能复盘

| 被下线功能 | 时间 | 为什么移除 | 沉淀 |
|---|---|---|---|
| Electron 技术栈 | 2026-10-01 | 无法底层穿透、HTML5 拖出无真实移动回调、常驻内存 150MB+ | 确立 Native 双端路线 |
| 文件收集箱 `collection` | 2026-10-01 | 「只登记引用不搬移」与「分区即真实目录」认知冲突，清理逻辑臃肿 | 收敛为单一强心智模型；遗留配置由 `RemovedPartition` 幂等剔除 |
| 智能规则箱 `smart` | 2026-10-01 | 缺乏高频场景，规则匹配易造成意外移动 | 去除过度自动化 |
| 接管桌面空白右键 | 2026-09-29 | 抢占系统事件破坏原生操作习惯 | 绝不污染系统原生交互 |
| Windows 死代码 `BalanceColumns` | 2026-09-30 停调用 / 10-11 删实现 | 从未被调用、与 mac 列式 DP 不对齐 | 保留真正在用的 `BalancedColumnRanges` 全部注释；删代码前确认注释跟着活下来 |
| 对齐模式 `grid` | 2026-10-11 | 与 `top` 差异极小却多维护一套分支 | 老配置由三端 `normalizedAlignMode` 回退成 `top`，有逐坐标测试 |
| 快捷键功能键写死区间 | 2026-10-11 修正 | `(96...111)` 看着像 F1–F12，实际漏 F1/F2/F4、放行 F13/F14/F16，配置写 `F1` 被静默丢弃 | 键码表收拢到 `FunctionKeys`、逐数字标 `kVK_*`、单测锁死。**无规律魔数必须和出处写同一行** |
| left/right 用 next-fit | 2026-10-12 | 会把后面更矮、本可塞下的分区白留给下一列 | 改 first-fit 三端同步；分组类型从 `Range<Int>` 改为 `[[Int]]`。**「贪心即最优」只在保序连续分组下成立** |
| 没建主菜单 → 文字复制贴不出 | 2026-10-16 | 无边框 `NSPanel` 上文本控件收不到标准编辑快捷键，且静默失效 | 新增 `MainMenu.swift`，`target=nil` 走响应链。**AppKit 标准编辑命令不是免费的，有隐式依赖** |
| 文件复制只写进程内剪贴板 | 2026-10-17 | 访达读 `NSPasteboard`，不知道桌岛复制过什么 | `⌘C` 双写、`⌘X` 只进程内。**断言「不写某处」时必须问「谁会读那一处」** |
| 分区外观三滑杆（圆角/模糊/不透明度） | 2026-12-09 | 极少调整，却长期与内容区重叠、把「外观」卡片撑宽 | UI 只留标题色/正文色/背景色；圆角固定 `Look.cornerRadius`、模糊固定默认档、不透明度跟随全局「背景不透明度」（全局项是另一项，仍在）；`PartitionLook` 常量保留给渲染与老配置读取 |

---

<div align="center">
  <sub>🏝️ DeskIsle · 让桌面重归平静、秩序与美感</sub><br />
  <sub>Zero-to-One Engineering Guide · macOS Baseline · Single Source of Truth</sub>
</div>
