import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const root = fileURLToPath(new URL('../', import.meta.url));
const sources = join(root, 'apple/Sources/ReactNativeWatchOSCxx');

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
