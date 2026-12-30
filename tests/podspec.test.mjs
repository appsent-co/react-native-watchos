import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

// Linux CI doesn't run CocoaPods. The watch app supplies the React Native
// symbols these pods need, even when the Podfile requests dynamic frameworks.
for (const name of ['RNWatchConnectivity', 'ReactNativeWatchOS']) {
  test(`${name} opts into static linkage in its podspec`, () => {
    const spec = new URL(`../${name}.podspec`, import.meta.url);
    assert.match(
      readFileSync(spec, 'utf8'),
      /^\s*s\.static_framework\s*=\s*true\b/m
    );
  });
}
