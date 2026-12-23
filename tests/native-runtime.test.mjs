import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const root = fileURLToPath(new URL('../', import.meta.url));
const sources = join(root, 'apple/Sources/ReactNativeWatchOSCxx');

test('Metro endpoints, paired relay, and watch shake recognition', (t) => {
  if (spawnSync('swiftc', ['--version']).error?.code === 'ENOENT') {
    return t.skip('Swift compiler unavailable');
  }
  const directory = mkdtempSync(join(tmpdir(), 'rnw-dev-support-'));
  t.after(() => rmSync(directory, { recursive: true, force: true }));
  const support = join(root, 'apple/Sources/ReactNativeWatchOS/DevSupport');
  const binary = join(directory, 'dev-support');
  execFileSync('swiftc', [
    '-DDEBUG',
    '-module-cache-path',
    join(directory, 'cache'),
    join(support, 'DeviceDebugBundle.swift'),
    join(support, 'MetroRelay.swift'),
    join(support, 'MetroServer.swift'),
    join(support, 'ShakeGesture.swift'),
    join(root, 'tests/dev-support.test.swift'),
    '-o',
    binary,
  ]);
  execFileSync(binary);
});

test('native buffer range regressions', () => {
  const directory = mkdtempSync(join(tmpdir(), 'rnw-native-tests-'));
  try {
    const binary = join(directory, 'native-runtime');
    execFileSync(process.env.CXX || 'c++', [
      '-std=c++17',
      '-Wall',
      '-Wextra',
      '-Werror',
      `-I${sources}`,
      join(root, 'tests/native-runtime.test.cpp'),
      '-o',
      binary,
    ]);
    execFileSync(binary);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});
