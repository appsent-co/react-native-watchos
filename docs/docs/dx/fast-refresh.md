---
title: Fast Refresh
sidebar_position: 2
---

# Fast Refresh

Run a Debug build with [`withWatchosMetro`](./metro) and save a change to
a component. The watch receives updated modules over HTTP. React keeps
local state when the component and its Hooks are compatible.

The renderer starts Fast Refresh automatically when it loads a Metro
development bundle. Existing entries that import
`@appsent-co/react-native-watchos/dev-support` can keep that import.
Release bundles omit the update client.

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

Restart Metro after updating the SDK or editing `metro.config.js`. The
watch keeps one HTTP request open at `/__watchos_refresh` and starts a new
one after each response. The endpoint is part of `withWatchosMetro`.
It uses the same host and port as the development bundle.

After a short interruption the watch retries from its last update. If
Metro restarts or discards the old session, the watch requests a fresh
bundle. To reload manually, shake the watch and tap **Reload**, or
relaunch the app in the simulator. A full reload resets React state.
