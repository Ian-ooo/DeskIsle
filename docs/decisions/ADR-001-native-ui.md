# ADR-001 跨平台技术路线

三端各自使用原生 UI 和系统集成：macOS 用 AppKit / SwiftUI，Windows 用 WPF / Win32，HarmonyOS 用 ArkTS / ArkUI。

不为了复用界面把现有桌面端改成 Electron 或其他统一 UI 框架。桌面悬浮岛的穿透、层级和全屏让位依赖各系统的窗口能力。
