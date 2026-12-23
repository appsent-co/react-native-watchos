import SwiftUI
import ReactNativeWatchOSCxx

/// Drop-in view that owns a `ReactNativeWatchOSHost`, loads JS from the
/// given URL, renders it, and surfaces load errors. In DEBUG builds a
/// shake gesture opens a dev menu with Reload.
///
/// For production / advanced setups (custom error UX, statically-bundled
/// JS, an externally-owned host), use `RNWRootView(host:)` directly and
/// assemble your own surrounding view.
public struct ReactNativeWatchOSView: View {
    private enum LoadState {
        case loading, loaded, failed(String)
    }

    @StateObject private var host: ReactNativeWatchOSHost
    @State private var loadState: LoadState = .loading
    @State private var reloadID = 0
    @State private var showErrorToast = false
    @State private var showOfflineNotice = false

    private let bundleURL: URL
    private let shakeToOpenDevMenu: Bool

    public init(bundleURL: URL, shakeToOpenDevMenu: Bool = true) {
        self.bundleURL = bundleURL
        self.shakeToOpenDevMenu = shakeToOpenDevMenu
        _host = StateObject(wrappedValue: ReactNativeWatchOSHost())
    }

    public var body: some View {
        RNWRootView(host: host)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay {
                if host.root.isEmpty {
                    switch loadState {
                    case .loading:
                        ProgressView()
                    case .failed(let message):
                        RNWBundleLoadError(
                            message: message, bundleURL: host.currentBundleURL ?? bundleURL, reload: reload
                        )
                    case .loaded:
                        EmptyView()
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if showErrorToast && !showingLoadError {
                    RNWErrorToast(embedded: host.currentBundleURL?.isFileURL == true) {
                        showErrorToast = false
                    }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if showOfflineNotice {
                    Button("Metro offline · Reload", action: reload)
                        .font(.footnote)
                        .controlSize(.small)
                        .task {
                            try? await Task.sleep(nanoseconds: 5_000_000_000)
                            if !Task.isCancelled { showOfflineNotice = false }
                        }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: showErrorToast)
            // Runtime JS errors (uncaught throws, promise rejections,
            // setTimeout callback throws) get stamped via console.error →
            // lastErrorAt. Bundle-load failures still go through load().
            .onChange(of: host.lastErrorAt) { newValue in
                if newValue != nil {
                    showErrorToast = true
                }
            }
            .task(id: reloadID) {
                // Register the JS reload handler before evaluating the bundle.
                host.onReloadRequest = reload
                await load()
            }
            .onDisappear { host.onReloadRequest = nil }
            .modifier(RNWDevMenuModifier(enabled: shakeToOpenDevMenu, reload: reload))
    }

    private var showingLoadError: Bool {
        if case .failed = loadState { return host.root.isEmpty }
        return false
    }

    private func reload() {
        reloadID += 1
    }

    private func load() async {
        loadState = .loading
        showErrorToast = false
        showOfflineNotice = false
        // Clear so a previous error doesn't re-trigger the toast.
        host.lastErrorAt = nil
        do {
            try await host.loadBundle(from: bundleURL)
            guard !Task.isCancelled else { return }
            loadState = .loaded
#if DEBUG
            showOfflineNotice = !bundleURL.isFileURL && host.currentBundleURL?.isFileURL == true
#endif
        } catch {
            guard !Task.isCancelled else { return }
            loadState = .failed(error.localizedDescription)
            showErrorToast = !host.root.isEmpty
#if DEBUG
            // Forward the JS stack (in userInfo["stack"]) to Metro so the
            // Expo CLI terminal shows the full trace.
            host.reportToMetro(
                level: "error",
                message: error.localizedDescription,
                stack: (error as NSError).userInfo["stack"] as? String
            )
#endif
        }
    }
}

// MARK: - Dev menu

#if DEBUG
/// Shake → confirmation dialog with Reload. Release builds use the no-op
/// variant below — no motion overhead, no `NSMotionUsageDescription`.
private struct RNWDevMenuModifier: ViewModifier {
    @StateObject private var shake = ShakeDetector()
    @State private var showDevMenu: Bool = false
    let enabled: Bool
    let reload: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { if enabled { shake.start() } }
            .onChange(of: enabled) { enabled in
                if enabled { shake.start() } else { shake.stop() }
            }
            .onDisappear { shake.stop() }
            .onChange(of: shake.shakeCount) { _ in showDevMenu = true }
            .confirmationDialog(
                "Dev Menu",
                isPresented: $showDevMenu,
                titleVisibility: .visible
            ) {
                Button("Reload", action: reload)
                Button("Cancel", role: .cancel) { }
            }
    }
}
#else
private struct RNWDevMenuModifier: ViewModifier {
    let enabled: Bool
    let reload: () -> Void
    func body(content: Content) -> some View { content }
}
#endif
