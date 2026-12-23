---
title: Errors and reloading
sidebar_position: 3
---

# Errors and reloading

`ReactNativeWatchOSView` shows a spinner while the bundle loads and the
React view is empty. If loading fails, tap **Reload** to retry. In Debug,
scroll through the error message and the requested bundle URL to check
which Metro server the watch tried to reach. These details are available
even if the watch is offline.

While the app is running, JavaScript errors show a dismissible banner.
The watch sends Debug console messages and bundle errors to the
[configured Metro server](../expo-plugin#dev-server-endpoint).

## Open the dev menu

In Debug, shake the watch and tap **Reload** to fetch a fresh bundle.
The detector ignores the first second after the view appears, then looks
for three separate acceleration peaks of at least 3.2 g within half a
second. A single spike from raising your wrist won't open the menu.

To disable motion detection, pass `shakeToOpenDevMenu: false` in
`ContentView.swift`. The load error screen still offers **Reload**.

```swift
ReactNativeWatchOSView(bundleURL: bundleURL, shakeToOpenDevMenu: false)
```
