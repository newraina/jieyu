# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 项目概述

解语 (Jieyu) 是一个开源 macOS 语音输入法应用。用户按住快捷键说话，松开后识别结果自动填入当前焦点输入框。语音识别基于阿里云 DashScope FunASR 实时流式 WebSocket API。

## 构建与部署

```bash
# 编译 Debug 版本
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project jieyu.xcodeproj -scheme Jieyu -configuration Debug build

# 终止旧进程并部署到应用程序文件夹
pkill -f "解语 Dev" 2>/dev/null; sleep 0.5
rm -rf "/Applications/解语 Dev.app"
cp -R ~/Library/Developer/Xcode/DerivedData/jieyu-hcybrwcytywwwcclvvypkisjwjpo/Build/Products/Debug/解语\ Dev.app "/Applications/解语 Dev.app"
```

替换后首次启动可能需要重新授予辅助功能权限。

```bash
# 生成开发版图标
swift tools/generate_dev_icon.swift jieyu/Assets.xcassets/AppIconDev.appiconset
```

## 架构

纯 Swift + SwiftUI macOS 应用，无第三方依赖，最低支持 macOS 14.0。Xcode project（非 SPM），单 target "Jieyu"。Debug 构建产物名为"解语 Dev"（bundle id: `com.newraina.jieyu.dev`），Release 为正式版（`com.newraina.jieyu`）。

### 核心数据流

```
快捷键按下 → AppDelegate → SpeechInputViewModel.handleShortcutPressed()
  → FunASRRealtimeClient.start()  (WebSocket 连接 DashScope)
  → MicrophoneAudioCapture.start() (采集麦克风 PCM 16kHz)
  → 音频流 sendAudio() → WebSocket
  → 服务端返回 partial/final 结果 → onEvent 回调更新 UI

快捷键松开 → handleShortcutReleased()
  → stopRecognitionAndInsert()
  → TextInsertionService.insert() 写入焦点输入框
```

### 关键模块

- **SpeechInputViewModel** — 中枢 ViewModel，协调所有组件，管理状态机（待机→连接中→识别中→收尾中→完成/失败）
- **FunASRRealtimeClient** — 封装 DashScope FunASR WebSocket 双工协议（run-task / finish-task / result-generated），JSON 使用 snake_case 编解码
- **MicrophoneAudioCapture** — AVAudioEngine 采集麦克风，重采样转为 16kHz mono Int16 PCM
- **GlobalShortcutMonitor** — 两种快捷键模式：Carbon Hot Key API（Option+Space）和 NSEvent flagsChanged 监听（右 Command / Fn / 右 Option）
- **TextInsertionService** — 双策略文本插入：优先剪贴板+模拟 Cmd+V（会保存/恢复原剪贴板内容），fallback 使用 Accessibility API 直接设置 AXValue
- **SpeechOverlayWindowController** — 屏幕下方居中浮动面板（NSPanel, nonactivatingPanel），显示识别状态和实时文本

### 权限要求

App Sandbox 开启，需要：麦克风（`com.apple.security.device.audio-input`）、网络（`com.apple.security.network.client`）、辅助功能（运行时通过 `AXIsProcessTrusted` 检查）。
