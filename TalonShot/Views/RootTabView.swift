import SwiftUI

struct RootTabView: View {
    @Environment(TalonShotStore.self) private var store

    var body: some View {
        @Bindable var bindableStore = store
        ZStack(alignment: .top) {
            TabView(selection: $bindableStore.selectedTab) {
                StitchWorkspaceView()
                    .tabItem {
                        Label(TalonTab.stitch.rawValue, systemImage: TalonTab.stitch.systemImage)
                    }
                    .tag(TalonTab.stitch)

                StudioEditorView()
                    .tabItem {
                        Label(TalonTab.studio.rawValue, systemImage: TalonTab.studio.systemImage)
                    }
                    .tag(TalonTab.studio)

                WebpageCaptureView()
                    .tabItem {
                        Label(TalonTab.web.rawValue, systemImage: TalonTab.web.systemImage)
                    }
                    .tag(TalonTab.web)

                ScreenshotVaultView()
                    .tabItem {
                        Label(TalonTab.vault.rawValue, systemImage: TalonTab.vault.systemImage)
                    }
                    .tag(TalonTab.vault)
            }

            if let toast = store.toastMessage {
                ToastBanner(message: toast, isError: store.toastIsError)
                    .padding(.top, 8)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .animation(.spring(duration: 0.28), value: store.toastMessage)
    }
}

private struct ToastBanner: View {
    let message: String
    let isError: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? TalonTheme.accentAmber : TalonTheme.accentGreen)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.84))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        )
    }
}
