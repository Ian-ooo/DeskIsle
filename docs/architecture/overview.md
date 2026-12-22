# 架构总览

三套原生应用，一套产品契约。macOS（Swift / AppKit / SwiftUI）是行为基线，Windows（C# / WPF / Win32）按契约对齐，HarmonyOS（ArkTS / ArkUI）以后复用同一套业务语义，不照搬桌面悬浮岛。

不把两端 UI 收成一套跨平台界面，也不把现有原生栈换成 Electron。

## 层次

| 层 | 放什么 | 放在哪 |
|---|---|---|
| Product Contracts | 字段、枚举、Schema、兼容规则、Fixtures | 仓库根 `contracts/` |
| Domain / Core | 分区、任务、便签、布局规则、状态转换 | 各端自己的语言实现 |
| Platform Adapters | 文件、窗口、显示器、权限、剪贴板、存储 | 各端独立 |
| Native Presentation | 窗口、控件、动画 | 各端独立 |
| Verification | Schema 校验、跨端结果比较 | `tools/`，再加各端 CI |

领域层不引用窗口句柄、AppKit / WPF / ArkUI 控件或系统屏幕 API。系统能力等真有调用方时再做成 Adapter，不先铺空接口。

## 现在还没做的事

应用入口、分区视图和 Config 已按原有 MARK 拆到扩展或分部类里，调用关系保持原样。配置按 Schema v1 读写，两端都写版本号 1。存储属性仍留在类型声明中，因为 Swift 扩展不能放存储属性。跨文件需要互访的成员从文件级 private 放宽到模块内部，没有改成对外 API。

Windows 纯逻辑由 DeskIsle.Core 编译，主工程和测试工程都引用它。源文件仍在原来的目录，避免把「搬家」和「改行为」混成一次提交。

HarmonyOS 工程仍然等桌面契约稳定、并且本机有 Harmony SDK 之后再建立。这里不放一个编不过的空工程。

## 数据四类

| 类别 | 例子 | 存储 |
|---|---|---|
| Product Data | 分区元数据、任务、便签正文、发票字段 | 目前仍在配置 JSON 的分区对象里；将来若拆出 SQLite，再单独做版本迁移 |
| Device Data | 窗口位置尺寸、按屏偏好、布局预设 | 配置 JSON，默认不跨设备覆盖 |
| Platform Data | 屏稳定键、运行时 screenId、钥匙串 / DPAPI 里的 PIN | 平台私有，不把原始系统标识当同步主键 |
| User Files | 映射目录里的真实文件；发票分区目录里的导入副本 | 映射文件留在用户磁盘。发票副本由应用写入自己的数据目录，配置只存路径 |

业务功能还没落地之前，不预先建数据库。
