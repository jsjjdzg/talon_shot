import ReplayKit
import SwiftUI

/// Wraps RPSystemBroadcastPickerView and guides the user through Picsew-style live scrolling capture.
struct LiveScrollCaptureSheet: View {
    @Environment(TalonShotStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Hero ReplayKit Broadcast Trigger
                    TalonCard(padding: 20) {
                        VStack(spacing: 16) {
                            ZStack {
                                Circle()
                                    .fill(TalonTheme.brandGradient)
                                    .frame(width: 78, height: 78)
                                    .shadow(color: TalonTheme.brand.opacity(0.35), radius: 14, y: 6)
                                BroadcastPickerRepresentable(
                                    preferredExtension: TalonShotSharedConfig.broadcastExtensionBundleID
                                )
                                .frame(width: 78, height: 78)
                            }

                            VStack(spacing: 6) {
                                Text("点击上方按钮开始滚动长截图")
                                    .font(.headline)
                                    .foregroundStyle(TalonTheme.text)
                                Text("在系统弹窗中点击「开始直播」，切到任意 App 匀速下滑，完成后点顶部红色状态栏停止即可自动拼接。")
                                    .font(.footnote)
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(TalonTheme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    if let pending = store.pendingBroadcastSession {
                        TalonCard {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Label("已捕获滚动录屏", systemImage: "sparkles.rectangle.stack.fill")
                                        .font(.headline)
                                        .foregroundStyle(TalonTheme.accentGreen)
                                    Spacer()
                                    TalonBadge(text: "\(pending.frameFilenames.count) 帧", color: TalonTheme.accentGreen)
                                }
                                Text("分辨率 \(pending.pixelWidth)×\(pending.pixelHeight)，可立即智能去重拼接为无损长图。")
                                    .font(.caption)
                                    .foregroundStyle(TalonTheme.muted)
                                HStack(spacing: 10) {
                                    Button {
                                        Task {
                                            dismiss()
                                            await store.importPendingBroadcastSession()
                                        }
                                    } label: {
                                        Label("一键拼接成长图", systemImage: "wand.and.stars")
                                            .font(.subheadline.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent)

                                    Button("丢弃", role: .destructive) {
                                        store.dismissPendingBroadcastSession()
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }

                    TalonCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("3 步拍出丝滑长截图")
                                .font(.subheadline.weight(.semibold))
                            stepRow(index: 1, title: "启动滚动截屏", detail: "点上方圆形按钮（或在控制中心长按「屏幕录制」选择 TalonShot 滚动截屏）")
                            stepRow(index: 2, title: "切到目标页面匀速滑动", detail: "保持平稳节奏向下滚动，扩展会自动跳过静止画面并过滤状态栏时钟变动")
                            stepRow(index: 3, title: "停止录制并回到 TalonShot", detail: "点击左上角红条停止后切回本 App，自动弹窗一键无缝拼成长图")
                        }
                    }
                }
                .padding(16)
            }
            .background(TalonTheme.canvas)
            .navigationTitle("滚动录屏长截图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                store.refreshPendingBroadcastSession()
            }
        }
    }

    private func stepRow(index: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(TalonTheme.brand))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(TalonTheme.muted)
            }
        }
    }
}

struct BroadcastPickerRepresentable: UIViewRepresentable {
    let preferredExtension: String

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 78, height: 78))
        picker.preferredExtension = preferredExtension
        picker.showsMicrophoneButton = false
        for subview in picker.subviews {
            if let button = subview as? UIButton {
                let config = UIImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
                button.setImage(UIImage(systemName: "record.circle", withConfiguration: config), for: .normal)
                button.tintColor = .white
            }
        }
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
