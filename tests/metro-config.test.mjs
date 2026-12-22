import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

const require = createRequire(import.meta.url);
const exampleRoot = new URL('../example/', import.meta.url).pathname;
const { withWatchosMetro } = require('../metro-config');

test('registers watchos as a resolver platform', () => {
  const config = withWatchosMetro({ projectRoot: exampleRoot });
  assert.ok(config.resolver.platforms.includes('watchos'));
  assert.deepEqual(config.resolver.unstable_conditionsByPlatform.watchos, [
    'react-native',
  ]);
  withWatchosMetro(config);
  assert.equal(
    config.resolver.platforms.filter((p) => p === 'watchos').length,
    1
  );
});

test('teaches Expo autolinking that watchos has no RN host package', () => {
  withWatchosMetro({ projectRoot: exampleRoot });
  const { getSupportPackageForPlatform } = require(
    require.resolve('expo/internal/unstable-autolinking-exports', {
      paths: [exampleRoot],
    })
  );
  assert.equal(getSupportPackageForPlatform('watchos'), null);
  assert.equal(getSupportPackageForPlatform('ios'), 'react-native');
  assert.equal(getSupportPackageForPlatform('tvos'), 'react-native-tvos');
  assert.throws(() => getSupportPackageForPlatform('unknown-platform'));
});

test('wraps Expo 58 read-only exports once and preserves live getters', (t) => {
  const projectRoot = mkdtempSync(join(tmpdir(), 'rnw-metro-'));
  t.after(() => rmSync(projectRoot, { recursive: true, force: true }));
  const internal = join(projectRoot, 'node_modules/expo/internal');
  mkdirSync(internal, { recursive: true });
  const entry = join(internal, 'unstable-autolinking-exports.js');
  writeFileSync(
    entry,
    `const lookup = platform => {
      if (platform === 'ios') return 'react-native';
      throw new Error('Unknown ' + platform);
    };
    Object.defineProperty(exports, 'getSupportPackageForPlatform', { get: () => lookup });
    Object.defineProperty(exports, 'live', { get: () => exports.value });`
  );
  const original = require(entry);
  withWatchosMetro({ projectRoot });
  const wrapped = require(entry);
  withWatchosMetro({ projectRoot });
  assert.equal(require(entry), wrapped);
  assert.equal(wrapped.getSupportPackageForPlatform('watchos'), null);
  assert.equal(wrapped.getSupportPackageForPlatform('ios'), 'react-native');
  assert.throws(
    () => wrapped.getSupportPackageForPlatform('other'),
    /Unknown other/
  );
  assert.throws(
    () => original.getSupportPackageForPlatform('watchos'),
    /Unknown watchos/
  );
  original.value = 42;
  assert.equal(wrapped.live, 42);
});
