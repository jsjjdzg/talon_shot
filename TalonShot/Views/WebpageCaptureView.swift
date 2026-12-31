import SwiftUI
import WebKit

struct WebpageCaptureView: View {
    @Environment(TalonShotStore.self) private var store
    @State private var urlInput = "https://www.apple.com/cn/"
    @State private var webModel = WebpageBrowserModel()
    @State private var isCapturing = false
    @State private var capturedImage: UIImage?

    private let quickLinks: [(String, String)] = [
        ("Apple", "https://www.apple.com/cn/"),
        ("GitHub", "https://github.com/trending"),
        ("少数派", "https://sspai.com"),
        ("维基百科", "https://zh.wikipedia.org")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Address bar
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "globe")
                                .foregroundStyle(TalonTheme.muted)
                            TextField("输入或粘贴网页链接…", text: $urlInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .submitLabel(.go)
                                .onSubmit { navigate() }
                            if !urlInput.isEmpty {
                                Button {
                                    urlInput = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(TalonTheme.muted)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(TalonTheme.elevated))

                        Button("前往") { navigate() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickLinks, id: \.0) { name, url in
                                Button(name) {
                                    urlInput = url
                                    navigate()
                                }
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(TalonTheme.elevated))
                                .foregroundStyle(TalonTheme.text)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(TalonTheme.surface)

                if webModel.progress > 0 && webModel.progress < 1.0 {
                    ProgressView(value: webModel.progress)
                        .tint(TalonTheme.brand)
                }

                WebViewContainer(model: webModel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom action bar
                HStack(spacing: 14) {
                    Button { webModel.webView.goBack() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!webModel.canGoBack)

                    Button { webModel.webView.goForward() } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!webModel.canGoForward)

                    Button { webModel.webView.reload() } label: {
                        Image(systemName: "arrow.clockwise")
                    }

                    Spacer()

                    Button {
                        Task { await captureFullWebpage() }
                    } label: {
                        if isCapturing {
                            HStack(spacing: 6) {
                                ProgressView().tint(.white).controlSize(.small)
                                Text("正在截取整页…")
                            }
                            .font(.subheadline.weight(.semibold))
                        } else {
                            Label("一键截取整页长图", systemImage: "camera.viewfinder")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isCapturing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(TalonTheme.surface)
                .overlay(alignment: .top) { Divider() }
            }
            .navigationTitle("网页整页长截图")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if webModel.webView.url == nil {
                    navigate()
                }
            }
            .sheet(item: Binding(
                get: { capturedImage.map(WebCapturePreviewItem.init) },
                set: { if $0 == nil { capturedImage = nil } }
            )) { item in
                NavigationStack {
                    VStack(spacing: 12) {
                        ScrollView {
                            Image(uiImage: item.image)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .padding(14)
                        }

                        HStack(spacing: 10) {
                            Button {
                                Task { await store.saveToPhotos(item.image) }
                            } label: {
                                Label("无损保存", systemImage: "square.and.arrow.down.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                capturedImage = nil
                                store.openInStudio(item.image, autoScanPrivacy: false)
                            } label: {
                                Label("打码 / 套壳", systemImage: "wand.and.stars")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                    }
                    .background(TalonTheme.canvas)
                    .navigationTitle("网页长图已生成")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { capturedImage = nil }
                        }
                    }
                }
            }
        }
    }

    private func navigate() {
        var trimmed = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "https://" + trimmed
            urlInput = trimmed
        }
        guard let url = URL(string: trimmed) else {
            store.showToast("网址格式不正确", isError: true)
            return
        }
        webModel.webView.load(URLRequest(url: url))
    }

    private func captureFullWebpage() async {
        isCapturing = true
        defer { isCapturing = false }
        do {
            let img = try await WebpageCaptureEngine.captureFullPage(from: webModel.webView)
            capturedImage = img
            store.showToast("整页长截图生成成功（\(Int(img.size.width))×\(Int(img.size.height))）")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct WebCapturePreviewItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

@MainActor
@Observable
final class WebpageBrowserModel: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    var canGoBack = false
    var canGoForward = false
    var progress: Double = 0
    private var observation: NSKeyValueObservation?

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        self.webView.navigationDelegate = self
        let updateState: @MainActor @Sendable (Double, Bool, Bool) -> Void = { [weak self] prog, back, forward in
            self?.progress = prog
            self?.canGoBack = back
            self?.canGoForward = forward
        }
        self.observation = webView.observe(\.estimatedProgress, options: [.new]) { wv, _ in
            Task { @MainActor in
                updateState(wv.estimatedProgress, wv.canGoBack, wv.canGoForward)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        progress = 1.0
    }
}

private struct WebViewContainer: UIViewRepresentable {
    let model: WebpageBrowserModel

    func makeUIView(context: Context) -> WKWebView {
        model.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
