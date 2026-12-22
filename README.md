# DeskIsle 桌岛

桌面上的原生浮岛：映射真实文件夹、待办和便签，贴在壁纸之上、普通窗口之下。macOS（Swift / AppKit + SwiftUI）是行为基线，Windows（.NET 8 / WPF + Win32）按同一套契约对齐。

<div align="center">
  <img src="mac/Assets/icon.png" width="140" height="140" alt="DeskIsle" />
  <p>
    <img src="https://img.shields.io/badge/macOS-Swift%205.9%2B%20%7C%20AppKit%20%2B%20SwiftUI-orange" alt="macOS" />
    <img src="https://img.shields.io/badge/Windows-.NET%208%20%7C%20WPF%20%2B%20Win32-blue" alt="Windows" />
    <img src="https://img.shields.io/badge/Schema-v1-success" alt="Schema v1" />
  </p>
</div>

新行为先在 macOS 落地，Windows 跟着对齐。两端口径不一致时以 macOS 为准。配置是 Schema v1，字段说明在 [`contracts/schema/v1.md`](contracts/schema/v1.md)。测试是否通过看当次 `swift test` / `dotnet test` 的输出。

查功能对齐看 [§6](#6-对齐与快捷键)，改代码前看 [§8](#8-避坑)。架构边界在 `docs/architecture`，决策在 `docs/decisions`。

## 目录

1. [仓库](#1-仓库)
2. [产品行为](#2-产品行为)
3. [两端契约](#3-两端契约)
4. [工程结构](#4-工程结构)
5. [配置](#5-配置)
6. [对齐与快捷键](#6-对齐与快捷键)
7. [构建与验证](#7-构建与验证)
8. [避坑](#8-避坑)

---

## 1. 仓库

```text
DeskIsle/
├─ README.md
├─ docs/                  # 架构总览与 ADR
├─ contracts/             # Schema v1、兼容说明、样例
├─ tools/
│  ├─ schema-validator/   # python3 tools/schema-validator/validate.py
│  ├─ crosscheck/         # 两端排版与纯逻辑对拍
│  └─ contract-tests/
├─ mac/                   # SwiftPM：DeskIsle / DeskIsleCore / DeskIsleLayout
├─ windows/               # WPF 主工程 + DeskIsle.Core
└─ dist/                  # 打包产物，不进源码
```

- 说明以本 README 为准。配置形状以 `contracts/` 为准。
- Windows 主工程是 `windows/DeskIsle.csproj`，解决方案是 `windows/DeskIsle.sln`。
- 打包产物在仓库根 `dist/`（例如 `dist/DeskIsle/`、`dist/DeskIsle-windows-x64.zip`）。
- 图标源在 `mac/Assets` 与 `windows/Assets` 各一份。
- `mac/Tools/probe/` 会真实移动鼠标键盘，跑之前确认机器上没有人在操作。截图按窗口 ID 取（`CGWindowListCopyWindowInfo` → `screencapture -l`）。

---

## 2. 产品行为

每块分区是一块无边框窗口（macOS `NSPanel`，Windows WPF `Window`）。四种类型共用同一套层级、穿透、拖动和折叠。

| 类型 | 内容 |
|---|---|
| `portal` | 映射一个真实目录 |
| `todo` | 待办 |
| `notes` | 纯文本便签 |
| `invoice` | 收集发票。创建时应用自建目录，导入图片或 PDF 的副本 |

首次安装不预置分区。光标不在分区或顶栏的可见形状上时，点击落到桌面或下面的应用。

### 2.1 窗口层级

分区之间四档，从高到低：**钉住 > 点击 > 悬停展开 > 静止**。

```text
钉住        .floating / HWND_TOPMOST          高于普通应用，跟进全屏 Space
点击        normal + 1 / HWND_TOP             高于悬停，也高于普通应用
悬停展开    normal，插在点击窗口后面           与普通窗口同层，不抢焦点
静止        DesktopIconLevel + 1 / HWND_BOTTOM 桌面图标之上、普通窗口之下
```

- 点中一块分区时，其它未钉住的分区降回静止层。失焦或点到别的应用、桌面时，这块也降回静止层。
- 悬停只从静止层抬到悬停层（Windows `SWP_NOACTIVATE`）。已经在点击层或钉住层的分区保持原层级。
- 同层按窗口真实前后顺序裁决（`NSApp.windows` 从前到后），不按分区数组下标。
- 光标已经落在更前面的分区上时，被盖住的折叠分区保持折叠，也不抬层。

### 2.2 穿透、缩放、磁吸、折叠

- 光标在圆角矩形内，或在四角 16pt 缩放手柄上时，窗口才接收点击。圆角切掉的区域保持穿透。拖窗口、拖边期间继续抓住鼠标。光标在所有窗口矩形之外时，不再逐个算圆角。
- 四边和四角都能缩放。下限跟随「分区最小高度」。双击底边只按内容调高度、保留宽度，并展开折叠分区。双击右边缘只重置宽度。双击标题文字进入行内重命名（最多 10 个字符）。双击标题栏中部空白则折叠或展开。
- 距本屏边缘或同一块屏上相邻分区 16pt 内吸附。另一块屏的窗口不参与。靠近顶栏时让出顶栏完整高度 100pt；顶栏隐藏时让出「顶部边界 + 16」。按住 Option / Alt 跳过吸附。
- 折叠动画 0.28 秒，高度收到 44pt。悬停已折叠的标题栏立即展开，移开后收回。0.45 秒延时只用于把文件拖到标题栏时的展开，和悬停预览是两条路径。移开后：这块正是当前点击选中的，回到点击层；否则回静止层。
- 位置锁（锁形按钮或按屏锁定）拦住拖动、缩放、双击自适应、折叠和删除，并弹出提示。它和下面的内容遮挡是两套开关。

自适应入口：

| 入口 | 宽度 | 折叠态 |
|---|---|---|
| 双击底边 | 保留，只调高度 | 展开 |
| 设置里「按内容自适应高度」 | 保留 | 展开 |
| 「所有分区自适应高度」 | 保留 | 保持折叠，只更新存下的展开高度 |
| 切换网格 / 列表后重算 | 保留 | 保持折叠 |
| 保存分区设置且没有手改高度 | 保留 | 保持折叠 |

位置夹取按实际显示高度算，折叠是 44pt。显示高度变了才把 `x/y` 收进本屏工作区；高度没变则窗口不动。

### 2.3 映射文件夹

- macOS 用 FSEvents，0.2 秒防抖，并且只认当前目录这一层的事件。流健康时，快速探测 10 秒、内容指纹 120 秒。流没建起来时改为 2 秒 / 30 秒。相邻指纹至少隔 25 秒，目录超过 500 项就不再算指纹。Windows 用 `FileSystemWatcher`。
- 聚焦后直接打字定位。0.85 秒内不同字母累加前缀；连敲同一字母则在匹配项之间循环。方向键按当前容器的真实列数移动。
- 单击选中，⌘/Ctrl 加选，⇧ 区间，点空白清空。选区只属于当前分区。
- `⌘C` 同时写入进程内剪贴板和系统剪贴板。`⌘X` 只写进程内，粘贴成功后清掉。`⌘⌫` 进废纸篓，`↩` / `F2` 重命名，空格预览。
- 双击图片打开内置预览，双击文件夹进入子目录，其它文件交给系统默认程序。内置解压支持 `zip` / `tar` / `gz` / `tgz`；包内没有单一根目录时，先建一个同名文件夹再解进去。预览窗口不抢焦点。
- 拖出交给系统：同卷移动，跨卷复制。拖入时悬停在子文件夹上只高亮那一行，整区高亮关掉。同名时三选一：保留两者、替换、停止。
- macOS 的网格和列表是两种布局，高度按 `viewMode` 分别计算。Windows 的条目始终按列表排，「网格」按钮只切换图标字形。

### 2.4 待办

回车新建，优先级分高 / 中 / 低。右键可标今天、明天或选一天；行上显示今天、明天、昨天或 `月/日`。没写日期的条目不进「今天」。「今天」只留未完成且今天到期或已过期的条目。标题栏显示 `完成数/总数`；有未完成的过期项时徽章变红，全部完成时变绿。

高度按 `44 + 输入栏 + 项数 × 行高 + 内边距` 计算。macOS 用实测字宽判断折行（半角 7.2 / 全角 12.9）。Windows 待办单行省略，不做折行补偿。外部文件拖进来时，用文件名建一条关联待办。

### 2.5 便签

纯文本。macOS 按 13pt 系统字体、行高 16pt 排版；Windows 用 Segoe UI、行高 16px。自动识别 URL 和带端口的 IPv4，按住修饰键点击打开。内容被遮挡时去掉链接属性和自动检测，避免光标扫过时露出地址；解除遮挡后再恢复。右键是拷贝全文、清空（二次确认）、导出 TXT。

### 2.6 发票

创建发票分区时，应用在自己的数据目录下建立专属文件夹，配置只存路径。导入把图片或 PDF **复制**进去，原件不动。同一张发票按发票号码判断；号码相同会提示已经存在。号码还没识别出来时，同一文件再次导入仍会提示。

分区里是紧凑列表：一行一张，小缩略图、截断抬头、日期、金额。识别失败时列表显示文件名，金额留空。点开详情可看原件，并手改抬头、金额、日期和报销标记。报销状态写在分区数据里，不改文件。列表可直接复制已存储的文件。标题区可按全部 / 未报销 / 已报销筛选，并按日期或金额排序。分区显示本月未报销金额合计。删除分区时询问只移除分区，还是连同该目录里的文件一起删。

金额、日期、抬头是本机尽力识别的草稿，必须可改、可手填。不做云识别、税务查验或自动入账。macOS 用 PDF 文本层和 Vision；Windows 把页面渲成图后走系统 OCR，缺中文语言包时回退到手填。

### 2.7 内容遮挡

4 位数字 PIN，用来挡住旁人一眼看到的内容。密码以 `v1$iterations$salt$hash`（PBKDF2-HMAC-SHA256）写入配置，不含明文。解锁只存在于本次运行，启动后重新遮挡。连续输错 5 次起锁定，30 秒起翻倍，最长 1 小时。

遮挡只盖标题栏下面的内容，不盖 44pt 标题栏。文案是「输入密码查看内容」，按钮是「查看内容」。框内默认四颗灰色星号，每输入一位点亮一位。右侧眼睛表示当前状态：划掉是隐藏，睁开并加亮是明文。明文时已输入的位显示数字，空位是下划线。原生插入光标藏在符号下面。遮挡层上没有改密码、移除和忘记密码。

设好密码后，分区设置里是三行：

| 行 | 步骤 | 完成条件 |
|---|---|---|
| 修改密码 | 当前密码 → 新密码 → 确认密码 | 当前密码走校验并计入锁定；确认步按钮才可点。「取消」只重置这一行 |
| 移除密码 | 当前密码 | 输满 4 位才能移除。通过后删除哈希、本机记录和本次解锁 |
| 忘记密码 | 确认本机身份 → 新密码 → 确认密码 | macOS 走 Touch ID 或登录密码，Windows 走当前账户密码。已有钥匙串或 DPAPI 记录也不能跳过，也不显示存着的 PIN |

标题栏在位置锁左侧另有手掌按钮，点一下立即重新遮挡。整机无键鼠输入超过设定时长（关 / 2 / 3 / 5 分钟，默认 2）也会重新遮挡。系统锁屏和睡眠立即遮挡。计时看整机最后一次输入，在别的应用里打字不会把便签锁上。

所有 PIN 框都是 4 位数字。遮挡中的分区不进全局搜索，不接受拖入，读屏也读不到正文。

### 2.8 对齐

算法在 `mac/Sources/DeskIsleLayout` 与 `windows/Services/LayoutEngine.cs`。

| 模式 | 排布 |
|---|---|
| `top` | 列优先。先用动态规划把列高拉开，再按列高从高到矮摆 |
| `left` | 贴左。逐列 first-fit：当前列塞不下就留给后面的列，列序就是填充顺序 |
| `right` | `left` 的几何镜像，`X = 屏宽 − Xleft − 分区宽` |

first-fit 会让分组不连续，所以三种模式的读序都用配置里的顺序，不用当前几何位置。按几何位置重排会越排越歪。`top` 的代价函数是 `(极差, 方向违例, 高度平方和)`。`left` / `right` 不再按列高重排，否则列序和填充顺序会脱开。

顶栏显隐时，整屏分区按新旧边距差一起平移（`LayoutEngine.topBarShift`）。

### 2.9 多屏

- 落盘归属是 `screenKey`。`screenId` 只表示这一次开机：Mac 写数字，Windows 写 `\\.\DISPLAYn`。
- 所属屏暂时不在线时，窗口可以临时画在别的屏上，配置里的归属和坐标保持不动。屏回来后再按配置搬回去。
- `createdScreenKey` 记录创建屏。用户把标题栏拖到另一块屏时，它和 `screenKey` 一起更新。新屏刚插上、系统把分区成批挪走、又和创建屏不符时，窗口回到创建屏。
- 同一块屏更换分辨率时，按玻璃上的物理尺寸等比换算 `x/y/width/height`，包含用户拖出的自定义宽度。用户主动切换或插拔时一步到位。休眠唤醒时先等到连续两帧屏幕尺寸一致，再换算，避免把握手中间态写进配置。

### 2.10 顶栏、搜索、预设

每块显示器顶部有一条胶囊顶栏，随按钮多少改变宽度。上面是新建、搜索、对齐、显隐和设置。显隐按屏记在 `topBarByScreen`。

全局搜索默认 `⌥⌘F`（Windows `Alt+F`）。一次查询同时搜映射目录、待办、便签和发票，五档打分：精确、单词前缀、连续子串、紧凑子序列、宽松子序列。遮挡中的分区不参与。

布局预设按屏保存位置、尺寸和排列模式，可以一键还原。

---

## 3. 两端契约

这些数两端各只有一处实现。改视图的留白或行高时，要同步高度标定。

### 3.1 间距

- 屏幕外边距、分区间距、磁吸阈值都是 16。距边缘 16pt 内贴合，按住 Alt 跳过。
- `bottomInset` 默认 40。Windows 传入的工作区已经扣过任务栏，40 是额外留白。macOS 传入的是含 Dock 的 `frame.height`，底边距按屏计算：`frame.height − visibleBand.bottom + gap`。主屏 Dock 60pt 时是 76，副屏无遮挡时是 16。
- 顶栏完整避让是 `40 + 44 + 16 = 100`。顶栏隐藏时是顶部边界再加 16：主屏菜单栏 25pt 时为 41，副屏为 16。
- `autoFitHeight` 只在显示高度真的变了时才夹 y。内容高度被最小高度顶住、算出来和当前一样时，双击底边不产生位移。

坐标 `(x, y)` 相对所属屏物理帧左上角，Y 向下。`visibleFrame` 已经扣掉菜单栏，不能拿它的高度当纵向总长。启动、唤醒、插拔只搬窗口，不改归属。用户把分区拖到另一块屏时才重算坐标并改写归属。松手吸附只和同一块屏上的分区比较。

### 3.2 键名

这些设置两端用同一个键，写在 `settings` 里。加载配置时若还带着旧键，会直接删掉。

| 语义 | 键 |
|---|---|
| 边缘磁吸 | `snapToEdges` |
| 折叠悬停展开 | `hoverPeekCollapsed` |
| 全局显隐快捷键 | `globalShortcut` |
| 全局搜索快捷键 | `searchShortcut` |
| 布局锁定（按屏） | `lockedByScreen` |
| 顶栏显隐（按屏） | `topBarByScreen` |
| 对齐模式（按屏） | `alignModeByScreen` |

`maxColumns`、`topHeightOrder`、`partitionWidthMode`、`customPartitionWidth` 也是两端同名。布局预设对象里的 `alignMode` 是这一份快照自己的排列方式，和 `settings.alignModeByScreen` 不是同一个字段。

### 3.3 高度

实现在 `DeskIsleLayout/PartitionMetrics` 与 `windows/Services/PartitionMetrics.cs`。

| 语义 | 键或函数 | 范围 |
|---|---|---|
| 默认高度 | `defaultPartitionHeight` | `[140, 本屏可用高 − 60]` |
| 最小高度 | `minPartitionHeight` | 同上；没单独设置时跟随默认高度 |
| 夹取 | `clampedPartitionHeight` | 两个偏好共用这一条 |
| 窗口高度 | `windowHeight` | `clamp(44 + 内容高, 下限, 可用高 − 60)` |

渲染下限和用户偏好取较大值。用户只能把下限抬高。拖边缩放下限跟随这项设置；折叠时窗口高度回到 44。

### 3.4 字号与输入框

字号集中在 macOS `DeskFont` / `AppType` 与 Windows `DeskFont` / `AppType`。调用点不再各写一套字号。

| 语义 | 值 |
|---|---|
| 顶栏与分区标题 / 顶栏图标 / 标题栏图标 / 类型字形 / 徽标 | 12.5 / 11.5 / 10 / 12.5 / 10 |
| 弹窗标题 / 标题图标 | 15 / 17 |
| 设置行标题 / 说明 / 元信息 | 13 / 11 / 10 |
| 表单输入框 | 13pt，内边距 8×5，圆角 6（Windows 高 30） |
| 遮挡层文字 | 11 |

便签正文、待办行内编辑、文件列表和 7/8/9pt 小图标不走上表，它们参与高度计算。

输入框只保留插入光标，没有焦点外圈。macOS 表单框用自绘圆角；Windows 在 `App.xaml` 里去掉键盘焦点蓝框。WPF 的 `TextBox` 模板不再绑定 `Padding`，因为 `TextBoxBase` 已经把它用在内部；`PasswordBox` 才显式绑定。

---

## 4. 工程结构

能纯算的逻辑不依赖窗口。UI 只负责呈现。

| 层 | macOS | Windows |
|---|---|---|
| 纯逻辑 | `mac/Sources/DeskIsleCore` | `windows/DeskIsle.Core` 编译的 Services / Models |
| 布局 | `mac/Sources/DeskIsleLayout` | `windows/Services/LayoutEngine.cs`（同样进 Core） |
| 窗口与视图 | `mac/Sources/DeskIsle` | `windows/Views`、`Controls`、`App.*.cs` |

macOS 可执行目标不能被测试目标导入，所以状态机、搜索、选择、密码和几何都在 `DeskIsleCore`、`DeskIsleLayout` 里。应用入口、分区视图和 Config 按职责拆在多个文件里，存储属性仍在类型声明中。

Windows 纯逻辑由 `DeskIsle.Core`（`net8.0`）编译。源文件仍在 `windows/Services` 与 `windows/Models`，Core 用 `Compile Include` 收进来，主工程排除这些文件。测试工程只引用 Core，因此可以在 macOS 上 `dotnet test`。新增纯逻辑文件时，把它加进 Core 的 `Compile Include`，并让主工程继续排除它。WPF 和 Win32 文件留在主工程。

字段、样例和兼容说明在 `contracts/`。HarmonyOS 工程等桌面契约稳定、并且本机有 SDK 之后再建立。

---

## 5. 配置

路径：

- macOS：`~/Library/Application Support/deskisle/config.json`
- Windows：`%APPDATA%\DeskIsle\`

写入先落到临时文件，再原子替换主文件，并更新 `.bak`。历史快照在 `history/`，一分钟内合并，最多留 20 份，设置里可以还原。主文件解析失败时用 `.bak`。

`schemaVersion` 为 1，写在 JSON 顶层。macOS 与 Windows 都写 `1`。缺这个字段时，下次保存补上。`screenKey`、`createdScreenKey`、`layoutPresets` 都是这一版的普通字段。分区还没有 `screenKey` 时，等屏幕枚举齐再补，拿不准就不写。`createdScreenKey` 缺了就用当时的 `screenKey` 补上，已有值不覆盖。还没建模的字段往返时原样保留。

---

## 6. 对齐与快捷键

✅ 表示当前两端都有。macOS 是基线。

| 模块 | 能力 | mac | Win | 口径 |
|---|---|:---:|:---:|---|
| 分区 | 映射文件夹 | ✅ | ✅ | 真实目录。macOS 网格/列表都参与高度；Windows 条目按列表排 |
| | 待办 | ✅ | ✅ | 回车新建、优先级、到期日、「今天」、过期徽章、文件拖入 |
| | 便签 | ✅ | ✅ | 纯文本、URL/IPv4、中文右键、导出 TXT |
| | 发票 | ✅ | ✅ | 自建目录、复制导入、列表与详情、报销筛选、本月未报销合计。识别是可改草稿 |
| 文件 | 键盘跳转 | ✅ | ✅ | 前缀累积、同键循环、方向键按真实列数移动 |
| | 拖出 / 拖入 | ✅ | ✅ | 真实文件引用；子文件夹高亮与整区互斥；同名三选一 |
| | 解压与预览 | ✅ | ✅ | zip/tar/gz/tgz；预览不抢焦点 |
| 窗口 | 缩放与自适应高度 | ✅ | ✅ | 下限跟随最小高度；双击底边只改高度 |
| | 折叠策略 | ✅ | ✅ | 只有用户点名的入口才展开折叠分区 |
| | 穿透与层级 | ✅ | ✅ | 钉住 > 点击 > 悬停展开 > 静止 |
| | 磁吸 | ✅ | ✅ | 16pt，只吸本屏边缘和相邻分区 |
| | 折叠与悬停 | ✅ | ✅ | 0.28s；悬停低于点击层和钉住层 |
| | 位置锁 | ✅ | ✅ | 拦住改变布局的操作 |
| 多屏 | 按屏管理 | ✅ | ✅ | 顶栏、显隐、对齐各自按屏 |
| | 坐标 | ✅ | ✅ | 相对物理帧左上角；归属看 `screenKey` |
| | 换分辨率 | ✅ | ✅ | `PhysicalGeometryScale` 按物理尺寸等比换算 |
| 全局 | 顶栏 | ✅ | ✅ | 每块屏一条，宽度随按钮变化 |
| | 搜索 | ✅ | ✅ | 五档打分；遮挡分区排除 |
| | 内容遮挡 | ✅ | ✅ | 遮挡层只有「查看内容」；设置里修改 / 移除 / 忘记分行 |
| | 布局预设 | ✅ | ✅ | 按屏保存，一键还原 |
| 数据 | 原子写入、`.bak`、20 份快照 | ✅ | ✅ | 临时文件替换，设置里可还原 |
| | Schema v1 | ✅ | ✅ | 两端都写顶层 `schemaVersion: 1` |

### 6.1 全局快捷键

| 操作 | macOS | Windows |
|---|---|---|
| 显示 / 隐藏分区 | `⌘⌥D` | `Alt+D` |
| 全局搜索 | `⌘⌥F` | `Alt+F` |

两条都可以重新录入。裸功能键只有 F1–F12 可以不带修饰键。macOS 功能键码不连续，判定用 `DeskIsleCore.FunctionKeys` 里的 `kVK_*` 枚举。

### 6.2 分区内快捷键

下表只在焦点位于文件列表、且不在输入框时生效。

| 快捷键 | 作用 |
|---|---|
| `⌘A` / `Ctrl+A` | 全选当前目录 |
| `Esc` | 有选区时清空 |
| `⌘C` / `Ctrl+C` | 复制到进程内和系统剪贴板 |
| `⌘X` / `Ctrl+X` | 剪切，仅分区内，粘贴成功后销毁 |
| `⌘V` / `Ctrl+V` | 粘贴，同名时三选一 |
| `⌘⌫` / `Delete` | 移入废纸篓 |
| `↩` 或 `F2` | 重命名当前单选 |
| `空格` | 预览图片或压缩包 |
| 方向键 / 字母 | 网格移动 / 0.85 秒前缀跳转 |

焦点在便签或搜索框时，`⌘C/X/V/A/Z` 走系统文本编辑，判据是 `FileOperations.isTextInputActive`。这条通道依赖 `MainMenu.swift`。文件复制和粘贴不挂到菜单上。

### 6.3 鼠标

| 操作 | 位置 | 结果 |
|---|---|---|
| 拖动 | 标题栏 44pt，避开按钮 | 移动分区，3pt 阈值 |
| 双击文字 | 标题文字 | 重命名，最多 10 字 |
| 双击 | 折叠按钮 | 0.28 秒收到 44pt，或展开 |
| 悬停 | 没被挡住的折叠标题栏 | 临时展开，留在点击层和钉住层下面 |
| 双击 | 底边 | 按内容调高度，保留宽度，并展开 |
| 拖边 | 四边 / 四角 | 缩放 |
| 拖动时按住 Option/Alt | 移动中的分区 | 跳过吸附 |
| 右键 | 文件夹空白 | 新建文件夹、粘贴、全选、在访达中打开、刷新 |
| 右键 | 便签正文 | 拷贝全文、清空、导出 TXT |

---

## 7. 构建与验证

### 7.1 macOS

环境：macOS 13+，Swift 5.9+，无第三方依赖。

```bash
cd mac
touch Sources/*/*.swift Tests/*/*.swift
swift build --disable-sandbox
swift test --disable-sandbox
bash deploy-local.sh
```

`touch` 用来推动 SwiftPM 的时间戳检查。编译和测试需要 `--disable-sandbox`。

`deploy-local.sh` 负责本机打包并替换正在运行的 app：编译、校验产物、备份到 `~/Documents/DeskIsle.app.backup-<时间>`、结束旧进程、换上新包、校验签名、打开并核对新进程。默认 ad-hoc 签名。要保留辅助功能授权时：

```bash
DESKISLE_SIGN_IDENTITY="DeskIsle Dev" bash deploy-local.sh
```

`build-app.sh` 只打包，不替换正在运行的 app。界面核对用窗口 ID 截图；Retina 上图片像素除以 2 才是逻辑点。

### 7.2 Windows

环境：Windows 10 1809+ / 11，.NET 8。本机 SDK 比 8 新时，测试和发布加上 `DOTNET_ROLL_FORWARD=Major`。

```bash
dotnet test windows/Tests/DeskIsle.Tests/DeskIsle.Tests.csproj
dotnet build windows/DeskIsle.sln
```

在 Windows 上也可以运行 `windows\build.bat`，产物在 `dist\DeskIsle\DeskIsle.exe`。

### 7.3 契约与对拍

```bash
python3 tools/schema-validator/validate.py
bash tools/crosscheck/run.sh
```

`mac/Tools/crosscheck/run.sh` 和 `windows/Tools/crosscheck/run.sh` 都转到仓库根的那份脚本。对拍比较 macOS 的 `CrosscheckDump` 和 `tools/crosscheck/csharp-crosscheck.py`。改了 Windows 纯逻辑时，同步那份 Python，否则对拍比的是旧直译。

---

## 8. 避坑

这里记已经发生过、并且当前代码就是按这个结论写的事。

**整窗拖动和文件拖出抢鼠标。** `isMovableByWindowBackground` 保持关闭。只有标题栏 44pt、并且避开按钮的区域能拖动窗口，位移超过 3pt 才算移动。

**多屏命中偏移。** AppKit 以主屏左下角为原点、Y 向上；全局鼠标以左上角为原点、Y 向下。命中和磁吸都先换到分区自己的局部坐标。

**复制到访达是空的。** `⌘C` 同时写进程内和系统剪贴板。`⌘X` 只写进程内，因为系统剪贴板没有「剪切文件」，写过去会变成复制。

**文件拖进子文件夹。** 悬停子条目时只高亮那一行，整区高亮关掉，松手时提示完整落点。

**遮挡层点进去没有光标。** 分区窗口不激活应用，同步 `makeFirstResponder` 时窗口往往还不是 key。等 `isKeyWindow` 成立后再聚焦。

**双击底边后整窗上移、贴住 Dock。** macOS 对齐使用本屏真实底边遮挡，而不是固定的 40。只有显示高度变了才夹 y。Windows 传入的工作区已经扣过任务栏。

**字号各写各的。** 标题、设置行、表单和遮挡层走 `AppType` / `DeskFont`。遮挡层三处都是 11pt。输入框没有焦点外圈，也不另画闪烁光标。

**悬停展开沉在别的分区下面。** 悬停从静止层抬到悬停层，因此能盖住其它静止分区，同时留在点击层和钉住层下面。

**被盖住的折叠分区升到点中分区上面。** 悬停层低于点击层。同层按窗口真实前后顺序判断。光标在前面那块分区上时，底下的折叠分区不展开、不抬层。

**无边框面板里文字复制无效。** 标准编辑命令依赖 `MainMenu.swift`，`target` 为空，走响应链。文件复制不挂到这个菜单上。

**功能键区间写错。** F1–F12 的键码不连续。允许的裸功能键收在 `FunctionKeys`，旁边标着对应的 `kVK_*`。

已退出产品、配置里若还出现则按当前规则收束：

| 项 | 现在怎么处理 |
|---|---|
| Electron 壳 | 两端都是原生窗口 |
| 智能规则分区 | 不再提供 |
| 接管桌面空白处右键 | 点击落到系统桌面 |
| 对齐模式 `grid` | `normalizedAlignMode` 当成 `top` |
| `left` / `right` 的 next-fit | 现在是 first-fit，分组用下标列表 |
| 分区外观的圆角、模糊、不透明度滑杆 | 圆角和模糊用固定值，不透明度跟随全局设置 |
