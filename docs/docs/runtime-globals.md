---
title: Runtime globals
sidebar_position: 6
---

# Runtime globals

The watch runtime is bare Hermes: nothing from React Native's
`InitializeCore` runs on the watch. The globals a bundle can rely on
come from three places — Hermes itself, the native host
([`RNWHermesHost.mm`](https://github.com/appsent-co/react-native-watchos/blob/main/apple/Sources/ReactNativeWatchOSCxx/RNWHermesHost.mm)),
which installs its set before the bundle is evaluated, and
[`src/polyfills.ts`](https://github.com/appsent-co/react-native-watchos/blob/main/src/polyfills.ts),
which adds the rest as a side effect of importing
`@appsent-co/react-native-watchos/renderer` or `/polyfills`.

| Global | Installed by | Notes |
| --- | --- | --- |
| `console.log` / `warn` / `error` / `info` | host + `polyfills` | Forwarded to Metro (`watchOS LOG …`) and the on-device log. |
| `setTimeout` / `clearTimeout` / `setInterval` / `clearInterval` | host | Microtasks are drained after every callback. |
| `setImmediate` / `clearImmediate` | `polyfills` | A macrotask over `setTimeout(fn, 0)` — never a microtask, see [Scheduling](#scheduling). |
| `queueMicrotask` | `polyfills` | Over a resolved promise. |
| `Symbol.asyncIterator` | `polyfills` | The registered symbol `Symbol.for('Symbol.asyncIterator')` — absent from this Hermes build, and without it every `for await` throws. |
| `atob` / `btoa` | Hermes | Built in, spec-shaped (invalid input throws). |
| `BigInt`, `DataView#getBigInt64` / `setBigInt64` | Hermes | Built in. |
| `XMLHttpRequest` | host ([`RNWXHR.mm`](https://github.com/appsent-co/react-native-watchos/blob/main/apple/Sources/ReactNativeWatchOSCxx/RNWXHR.mm)) | `responseType` `''` / `text` / `json` / `arraybuffer`; `blob` reads back `null`. |
| `fetch`, `Headers`, `Request`, `Response` | `polyfills` (`whatwg-fetch`) | Over `XMLHttpRequest`. |
| `ErrorUtils`, `reportError` | `polyfills` | Route uncaught errors to `console.error`. |
| `__RNW_DEV_SERVER` | Swift host (DEBUG) | `{ host, port, entry, scheme }` of the Metro that served the bundle. |

Not installed: `crypto`, `TextDecoder`, `URL`, `URLSearchParams`,
`AbortController`, `structuredClone`, `Blob`, `FormData`, `Event` /
`EventTarget`, `performance`, `Buffer`, `global`, and `Intl` (Hermes is built without it
on watchOS, so no `toLocale*`).

## Networking

Use `fetch` or `XMLHttpRequest` for HTTP(S). For messages between the watch
and its paired iPhone, use [Watch Connectivity](./watch-connectivity).

The watch runtime no longer provides `WebSocket`. Apple classifies
`URLSessionWebSocketTask` as low-level networking and restricts it to
specific use cases on watchOS. The simulator allows connections that a
physical watch may block. See [Apple’s TN3135](https://developer.apple.com/documentation/technotes/tn3135-low-level-networking-on-watchos).

## Import order

Host-installed globals exist before the first line of the bundle runs.
The renderer loads the polyfills and sets up [Fast Refresh](./dx/fast-refresh)
for Metro development bundles. Existing entries can keep importing
`@appsent-co/react-native-watchos/dev-support` first. If a library reads
`Symbol.asyncIterator` at module scope, load the polyfills first.

```ts
import '@appsent-co/react-native-watchos/polyfills';
```

The import is idempotent and feature-detects every global, so it is a
no-op where the real thing already exists (the phone, say).

## Scheduling

Hermes runs with a microtask queue and the host drains it after every
callback it dispatches (timers, network events, TurboModule promises), so
`await` / `.then` continuations run before the next timer tick.

`setImmediate` is deliberately a **macrotask** (`setTimeout(fn, 0)`), as
it is in React Native, even though `queueMicrotask` exists: React's
scheduler prefers `setImmediate` when present, and a microtask
`setImmediate` would run ahead of pending timers and could starve them.

A [full reload](./dx/fast-refresh) creates a fresh runtime. The host clears
the old runtime pointer on the JS queue before teardown. Timer and XHR
callbacks that arrive after that point are discarded.
