// Drop this file into your `targets/watch/` directory alongside `index.swift`
// (created by `npx create-target watch`) to get a working POC out of the box.
//
// `defaultBundleURL` returns:
//   - DEBUG: the Metro dev URL (`npx expo start`). Metro picks up
//     `index.watchos.{ts,tsx}` for the `?platform=watchos` request
//     when `metro.config.js` wraps the default config with
//     `withWatchosMetro` from `@appsent-co/react-native-watchos/metro-config`.
//   - Release: a file:// URL to `main.jsbundle` written into the watch
//     `.app` by the Expo plugin's Run Script Build Phase.
//
// In DEBUG builds, shake the watch to open the dev menu and tap Reload.
// Requires `NSMotionUsageDescription` in this target's Info.plist.

import SwiftUI
import ReactNativeWatchOS

struct ContentView: View {
    // pnpm workspace: Expo serves bundles under `/<package>/index.bundle`,
    // not `/index.bundle`. The `.watchos` suffix is required because Metro's
    // entry-point resolution treats the path literally — the `.watchos.*`
    // extension only applies to in-graph `require`s, not the entry itself.
    // Without it, `/example/index.bundle` resolves to `example/index.js`
    // instead of `example/index.watchos.tsx`. For non-monorepo apps drop
    // the `example/` prefix (or just omit the `entry:` arg — the default is
    // already `"index.watchos"`).
    //
    // The simulator uses 127.0.0.1:8081. Physical watches try the build
    // Mac, then the paired iPhone, then the embedded Debug bundle. Without editing this
    // file, the DEBUG endpoint can be overridden through the
    // `RNWDevServerHost` / `RNWDevServerPort` Info.plist keys, which this
    // target's Info.plist wires to the `RNW_DEV_SERVER_HOST` /
    // `RNW_DEV_SERVER_PORT` build settings:
    //   - 8081 already taken by another Metro (`npx expo start --port 8082`):
    //       xcodebuild ... RNW_DEV_SERVER_PORT=8082
    //   - physical watch reaching the Mac's LAN IP (plain http, allowed by
    //     the NSAllowsLocalNetworking ATS exception in Info.plist):
    //       xcodebuild ... RNW_DEV_SERVER_HOST=192.168.1.42
    //   - physical watch reaching Metro through an HTTPS tunnel:
    //       xcodebuild ... RNW_DEV_SERVER_HOST=https://watch.example.com
    // Explicit arguments still win over the plist:
    //   ReactNativeWatchOSHost.defaultBundleURL(entry: "example/index.watchos", host: "192.168.1.42")
    private let bundleURL = ReactNativeWatchOSHost.defaultBundleURL(entry: "example/index.watchos")

    var body: some View {
        // TurboModules auto-register on image load via `RCT_EXPORT_MODULE`
        // / `RNW_EXPORT_CXX_MODULE` — no explicit Swift provider list.
        // NativeMath (pure-C++) and NativeWatchInfo (ObjC + codegen)
        // declare themselves in their `.mm` files and the host picks
        // them up the first time JS calls `__turboModuleProxy('<name>')`.
        ReactNativeWatchOSView(bundleURL: bundleURL)
    }
}
