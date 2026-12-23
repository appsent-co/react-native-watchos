---
title: Installation
sidebar_position: 1
---

# Installation

This guide walks you from a fresh Expo project to a working watchOS
app rendering React via SwiftUI. If you already have an Expo iOS app,
skip to [Add the package](#add-the-package).

## Prerequisites

You'll need:

- **macOS** with **Xcode 16+** and the **watchOS SDK** installed
  (open Xcode → Settings → Components → install the watchOS
  simulator runtime).
- **Node.js 20+** and **pnpm** (or **npm** / **yarn** — examples
  below use `npx`/`pnpm`).
- An **Expo SDK 54+** project. If you don't have one yet:

  ```sh
  npx create-expo-app my-app
  cd my-app
  ```

- **Hermes enabled.** Hermes is the default for new Expo apps; if
  you've explicitly disabled it, re-enable it in `app.json`:

  ```json
  { "expo": { "jsEngine": "hermes" } }
  ```

## Add the package

```sh
npx expo install @appsent-co/react-native-watchos @bacons/apple-targets
```

[`@bacons/apple-targets`](https://github.com/EvanBacon/expo-apple-targets)
provides the watch target itself (icons,
Info.plist, capabilities). This package owns the runtime (JS engine,
renderer, autolinking, bundle delivery).

## Scaffold the watch target

```sh
npx react-native-watchos init
```

This runs Evan Bacon's `create-target watch` under the hood, then:

- drops a working
  [`ContentView.swift`](https://github.com/appsent-co/react-native-watchos/blob/main/plugin/templates/ContentView.swift)
  into `targets/<name>/` — this is the SwiftUI entry that hosts the
  React root view,
- adds the runtime's Info.plist keys to `targets/<name>/Info.plist`
  (`RNWDevServerHost` / `RNWDevServerPort`, the `NSAllowsLocalNetworking`
  ATS exception, `NSMotionUsageDescription`) — see
  [Dev-server endpoint](../expo-plugin#dev-server-endpoint),
- fills missing `displayName` and `icon` fields in
  `targets/<name>/expo-target.config.json` from `expo.name` and
  `expo.icon` in `app.json`. Local icon paths are relative to the target
  directory. For example, `./assets/icon.png` becomes `../../assets/icon.png`,
- scaffolds
  [`index.watchos.tsx`](https://github.com/appsent-co/react-native-watchos/blob/main/plugin/templates/index.watchos.tsx)
  at the project root — the JS entry the watch will load,
- patches `app.json` to register the
  `@appsent-co/react-native-watchos` config plugin **after**
  `@bacons/apple-targets`. Plugin order matters: the watch target
  must exist before this package wires the Swift Package into it.

### What just got generated

```
my-app/
├── app.json                  # plugin registered here
├── index.watchos.tsx         # watch JS entry (← edit this)
├── targets/
│   └── watch/
│       ├── ContentView.swift # hosts the React root view
│       ├── Info.plist
│       └── expo-target.config.json
└── ...
```

## Configure Metro

The watch bundle is served by the same Metro instance as your iOS
bundle, but at a different platform key (`watchos`). Wire the helper
into your `metro.config.js`:

```js title="metro.config.js"
const { getDefaultConfig } = require('expo/metro-config');
const {
  withWatchosMetro,
} = require('@appsent-co/react-native-watchos/metro-config');

module.exports = withWatchosMetro(getDefaultConfig(__dirname));
```

This teaches Metro to:

- resolve `*.watchos.{ts,tsx,js,jsx}` files for `?platform=watchos`
  requests,
- alias `react-native` to a tiny watchOS-safe shim (the upstream
  module pulls in iOS-only code via lazy getters),
- serve the watch bundle from the path the embedder expects.

## Prebuild and run

```sh
npx expo prebuild -p ios --clean
npx expo run:ios
```

`prebuild` regenerates `ios/` with the watch target attached. The
config plugin runs during this step — you'll see it install the
watch bundle build phase and run codegen for the
WatchConnectivity spec. On a physical watch, Debug builds include
the JavaScript and assets so the app can start even when Metro is offline.

When the target has an icon, `@bacons/apple-targets` generates the watch
icon in `targets/<name>/Assets.xcassets/` during prebuild. Edit the source
image or `expo-target.config.json` to change it. If the catalog contains
only generated assets, you can add its path to `.gitignore`.

When the iPhone simulator launches, open the **Watch** companion
window (Hardware → Devices → paired Apple Watch in older Xcode, or
File → New Window → Apple Watch in Xcode 16+). Your watch app
launches automatically alongside the phone app.

## Verify it's working

You should see `Hello from watchOS` on the watch face. Edit
`index.watchos.tsx`:

```tsx title="index.watchos.tsx"
import { render, Text, VStack } from '@appsent-co/react-native-watchos/renderer';

function App() {
  return (
    <VStack>
      <Text>Hello from watchOS 👋</Text>
    </VStack>
  );
}

render(<App />);
```

Save the file. Metro should deliver the edit and the greeting should now
include the wave emoji. Edits to the entry file may trigger a full reload.
See [Fast Refresh](../dx/fast-refresh) for how to keep component state.

## Troubleshooting

**The watch shows Metro offline.** The embedded Debug bundle is running.
Start Metro, open the iPhone Debug app and tap **Reload** on the watch.
The simulator uses `http://127.0.0.1:8081`. Physical watches try the Mac's
local addresses, then the paired iPhone over WatchConnectivity. If both
routes are unavailable, rebuild to pick up edits or use an HTTPS tunnel. See
[Dev-server endpoint](../expo-plugin#dev-server-endpoint).

**`Cannot find module 'react-native'` on the watch.** You forgot
`withWatchosMetro` in `metro.config.js` — the shim alias isn't
installed.

## Next steps

- Build a real screen — see [Your first screen](./your-first-screen).
- Browse the [Renderer overview](../renderer/overview) for the full
  component surface.
- Send data from the phone — see
  [Watch Connectivity](../watch-connectivity).
