---
title: Expo plugin
---

# Expo plugin

The config plugin in [`plugin/`](https://github.com/appsent-co/react-native-watchos/tree/main/plugin)
wires the Swift Package into your watch target and handles the
build-time glue:

- Adds the `ReactNativeWatchOS` Swift Package to the watch target.
- Runs autolinking so your TurboModules are registered.
- Lets you override the watchOS deployment target.
- Installs the bundle build phase for Release and physical Debug builds
  (`expo export:embed --platform watchos`).
- Runs codegen for the package's WatchConnectivity spec (`src/specs/`) and for the app's own specs.
- Adds the Info.plist keys the runtime's DEBUG path reads to
  `targets/<name>/Info.plist` when they are missing (see
  [Dev-server endpoint](#dev-server-endpoint) below).

The plugin is registered automatically by `npx react-native-watchos init`
into your `app.json` *after* `@bacons/apple-targets`. The plugin name
in `app.json` is `@appsent-co/react-native-watchos`.

> TODO: document the plugin's options (deployment target, custom
> entry file, codegen overrides).

## Release bundles

After updating the plugin, run `npx expo prebuild -p ios` to refresh the
watch target's bundle phase. It exports the watch entry through Metro,
then compiles it with the `hermesc` built alongside the watch runtime.
The phone's React Native version can use a different bytecode format.

If the Mac cannot run the packaged compiler, Xcode prints a warning and
keeps the minified JavaScript in `main.jsbundle`. The watch can load
that file directly, with extra compilation work at startup.

## Dev-server endpoint

The template calls `ReactNativeWatchOSHost.defaultBundleURL()`. In Debug,
the simulator uses `http://127.0.0.1:8081`. On a physical watch you can
build and launch without a tunnel, a hardcoded IP, or any extra settings.

### Automatic device builds

After upgrading the plugin, run `npx expo prebuild -p ios` once to refresh
the build phase, then rebuild the iPhone and watch apps. Each physical Debug build
embeds a development bundle and its assets. It also records the build
Mac's `.local` name, LAN addresses, and Metro port (`RCT_METRO_PORT` or
`8081`) in the built app. Release builds omit this information.

On launch and **Reload**, the watch checks Metro's `/status` at the
recorded addresses in parallel. If Metro responds, the app uses the
live bundle, images, Fast Refresh, and console forwarding. The three-second
timeout applies only to the status check.

If the watch can't reach the Mac directly, it asks the paired iPhone's
Debug app to fetch the watch bundle from its React Native Metro server.
The [WatchConnectivity relay](./dx/fast-refresh#fast-refresh-through-the-paired-iphone)
also carries Fast Refresh and console logs. Images use the embedded assets.

If there's no route to Metro, the watch displays **Metro offline · Reload**
briefly and runs the embedded bundle with `__DEV__` enabled. Offline logs
appear in Xcode's debug console. Tap the notice
or shake the watch and choose **Reload** to retry. While offline, rebuild
to pick up edits. Errors returned by a reachable Metro and JavaScript
exceptions still appear on the watch.

### Optional overrides

An explicit `RNW_DEV_SERVER_HOST` bypasses discovery, the phone relay,
and the offline fallback. Leave it empty for automatic device builds.
`npx react-native-watchos init` writes these keys into
`targets/<name>/Info.plist`, and the config plugin re-adds any that are
missing on every `expo prebuild` (existing values are never touched):

| Key | Value written | Read by |
| --- | --- | --- |
| `RNWDevServerHost` | `$(RNW_DEV_SERVER_HOST)` | `defaultBundleURL()` (DEBUG only) |
| `RNWDevServerPort` | `$(RNW_DEV_SERVER_PORT)` | `defaultBundleURL()` (DEBUG only) |
| `NSAppTransportSecurity.NSAllowsLocalNetworking` | `true` | ATS — lets the plain-`http://` bundle fetch reach a LAN / `.local` host from a physical watch |
| `NSMotionUsageDescription` | a dev-menu string | the shake-to-reload gesture |

Unset build settings expand to the empty string, which the runtime treats
as "use the default", so nothing changes until you pass them:

```sh
# 8081 is held by another Metro on this Mac
npx expo start --port 8082
xcodebuild ... RNW_DEV_SERVER_PORT=8082

# Physical Apple Watch on a reachable LAN
xcodebuild ... RNW_DEV_SERVER_HOST=192.168.1.42

# Physical Apple Watch using an HTTPS tunnel to Metro
xcodebuild ... RNW_DEV_SERVER_HOST=https://watch.example.com
```

### Physical watches and HTTPS tunnels

If neither device can reach the Mac over the LAN, you can optionally
start Metro and expose its port through a tunnel
(for example, `ngrok http 8081`). Set `RNW_DEV_SERVER_HOST` in Xcode's
Debug build settings to the tunnel's HTTPS origin and rebuild the watch
app. Use the origin alone, without the bundle path or query string.
The host adds the entry path and Metro parameters. Bundle requests,
images, Fast Refresh, console output, and load errors use that same origin.

- A bare host uses HTTP. `RNW_DEV_SERVER_PORT` overrides the detected
  port, including when the host is selected automatically.
- An `http://` or `https://` URL supplies its own port. Standard ports
  80 and 443 are omitted. Include any custom port in the URL, such as
  `https://watch.example.com:8443`.
- Explicit Swift arguments to `defaultBundleURL(host:port:)` take
  precedence. For example, `defaultBundleURL(host: "https://watch.example.com")`
  uses HTTPS on port 443.

Release builds load the embedded `main.jsbundle` and ignore these settings.
