import SwiftUI

/// Keep recovery available even when the watch cannot reach Metro.
struct RNWBundleLoadError: View {
    let message: String
    let bundleURL: URL
    let reload: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Couldn't load app")
                        .font(.headline)
                        .foregroundStyle(.red)
#if DEBUG
                    Text(verbatim: message)
                        .font(.footnote)
                    Text(verbatim: bundleURL.absoluteString)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
#endif
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
            Button("Reload", action: reload)
        }
    }
}

/// Dismissible banner for errors while the app is running.
struct RNWErrorToast: View {
    let embedded: Bool
    let onDismiss: () -> Void

    private var message: String {
#if DEBUG
        embedded ? "Error · Check Xcode" : "Error · Check Metro"
#else
        "App error"
#endif
    }

    var body: some View {
        Button(action: onDismiss) {
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(.red.opacity(0.85), in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }
}
