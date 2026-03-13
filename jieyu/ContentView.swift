import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: SpeechInputViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            configurationCard
            permissionCard
            latestResultCard
        }
        .padding()
        .frame(minWidth: 760, minHeight: 560)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: viewModel.isRunning ? "waveform.circle.fill" : "mic.circle.fill")
                .font(.system(size: 42))
                .foregroundStyle(viewModel.isRunning ? .red : .accentColor)

            VStack(alignment: .leading, spacing: 4) {
                Text("解语")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                Text("按住说话，松开即填入")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(viewModel.statusText)
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.quaternary, in: Capsule())
        }
    }

    private var configurationCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("连接配置")
                .font(.title3.weight(.semibold))

            Picker("地域", selection: $viewModel.selectedRegion) {
                ForEach(FunASRRegion.allCases) { region in
                    Text(region.title).tag(region)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 8) {
                Text("唤起快捷键")
                    .font(.headline)

                Picker("唤起快捷键", selection: $viewModel.selectedShortcut) {
                    ForEach(ShortcutPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                Text("默认推荐 Option + Space。右 Command、Fn 和右 Option 会按住开始、松开结束，方便对齐语音输入法习惯。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("DashScope API Key")
                    .font(.headline)
                SecureField("sk-xxx", text: $viewModel.apiKey)
                    .textFieldStyle(.roundedBorder)
                Label("首次开始识别时，macOS 可能弹出“存储到钥匙串”的确认框。这是解语用系统钥匙串安全保存 API Key，避免明文落盘。", systemImage: "key.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Text(viewModel.shortcutDescription)
                .font(.body.weight(.medium))

            Text("识别时会在屏幕下方中间显示悬浮提示，松开快捷键后会通过 macOS 辅助功能接口把结果写回当前焦点输入框。")
                .font(.callout)
                .foregroundStyle(.secondary)

            if let errorText = viewModel.errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("系统权限")
                .font(.title3.weight(.semibold))

            permissionRow(title: "辅助功能", granted: viewModel.permissions.canControlFocusedElement)
            permissionRow(title: "麦克风", granted: true)

            if let guidance = viewModel.permissions.guidanceText {
                Text(guidance)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Button("重新检查权限") {
                viewModel.refreshPermissions(requestIfNeeded: true)
            }
            .buttonStyle(.bordered)
        }
        .padding(20)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func permissionRow(title: String, granted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
            Text(title)
            Spacer()
            Text(granted ? "已允许" : "未允许")
                .foregroundStyle(.secondary)
        }
        .font(.body)
    }

    private var latestResultCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("最近结果")
                .font(.title3.weight(.semibold))

            if !viewModel.interimText.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("识别中")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(viewModel.interimText)
                        .font(.title3)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if viewModel.committedSegments.isEmpty {
                        Text("\(viewModel.selectedShortcut.startPrompt)。完成后这里会显示最近一次识别成功的文本。")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }

                    ForEach(viewModel.committedSegments) { segment in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(segment.sentence.text)
                                .font(.body)

                            HStack(spacing: 10) {
                                Text("\(segment.sentence.beginTime)ms - \(segment.sentence.endTime ?? segment.sentence.beginTime)ms")
                                if let billedDuration = segment.billedDuration {
                                    Text("计费时长 \(billedDuration)s")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
        .padding(20)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
