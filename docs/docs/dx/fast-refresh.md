---
title: Fast Refresh
sidebar_position: 2
---

# Fast Refresh

Run a Debug build with [`withWatchosMetro`](./metro) and save a change to
a component. The watch receives updates directly or via the paired iPhone. React keeps
local state when the component and its Hooks are compatible.

The renderer starts Fast Refresh automatically when it loads a Metro
development bundle. Existing entries that import
`@appsent-co/react-native-watchos/dev-support` can keep that import.
Release bundles omit the update client.

## Fast Refresh through the paired iPhone

Install Debug builds of both apps and run Metro as usual. Leave
`RNW_DEV_SERVER_HOST` unset. If the physical watch can't reach Metro,
it tries the iPhone automatically. Open the companion app once and allow
local network access if prompted. Keep it open while editing if background
delivery is unreliable. The iPhone must be able to reach this project's Metro.

The autolinked iOS module handles watch bundle requests, Fast Refresh
polls, and logs. It shares the library's WatchConnectivity session and
requires no JS setup. If another native library owns the iPhone's
`WCSession.delegate`, the relay can't receive requests. The relay is
compiled only in Debug builds.

The first download can take longer over Bluetooth. Subsequent saves
send changed modules. The relay accepts responses up to 16 MiB. Log
entries over 40 KiB go to Xcode. Images come from the assets embedded at build
time, so rebuild the watch app after adding or changing an image.
App networking continues to use the watch's own connection.

## Keep state while editing

Put the component in a file that exports only React components. Leave
`render(...)` in the entry file.

```tsx title="index.watchos.tsx"
import { render } from '@appsent-co/react-native-watchos/renderer';
import Counter from './Counter';

render(<Counter />);
```

```tsx title="Counter.tsx"
import { useState } from 'react';
import { Button, Text } from '@appsent-co/react-native-watchos/renderer';

export default function Counter() {
  const [count, setCount] = useState(0);
  return (
    <Button onPress={() => setCount(count + 1)}>
      <Text>{`Count: ${count}`}</Text>
    </Button>
  );
}
```

Tap the button a few times, change `Count` to `Taps` in `Counter.tsx` and
save. The label should change while the number stays the same. Editing the
entry file or changing the order of Hooks can reset state.

## If changes stop appearing

If the watch launched with **Metro offline**, it is running the embedded
Debug bundle. Start Metro, open the iPhone app, shake the watch, and tap
**Reload**. Fast Refresh starts when the watch loads the live bundle.

Restart Metro after updating the SDK or editing `metro.config.js`. The
watch or phone keeps one HTTP request open at `/__watchos_refresh` and starts a new
one after each response. The endpoint is part of `withWatchosMetro`.
It uses the same host and port as the development bundle.

After a short interruption the watch retries from its last update. If
Metro restarts or discards the old session, the watch requests a fresh
bundle. To reload manually, shake the watch and tap **Reload**, or
relaunch the app in the simulator. A full reload resets React state.
