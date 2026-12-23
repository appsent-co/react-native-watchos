import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const cli = fileURLToPath(new URL('../cli/init.js', import.meta.url));

function init(t, expo, target = {}, extension = 'json') {
  const root = mkdtempSync(join(tmpdir(), 'rnw-init-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  if (expo) writeFileSync(join(root, 'app.json'), JSON.stringify({ expo }));
  // Stand in for create-target without invoking the network or an interactive prompt.
  const file = 'expo-target.config.' + extension;
  const config = JSON.stringify({ type: 'watch', entitlements: {}, ...target });
  writeFileSync(
    join(root, 'template'),
    extension === 'js' ? 'module.exports = ' + config : config
  );
  writeFileSync(
    join(root, 'npx'),
    `#!/bin/sh
set -e
test "$*" = "--yes create-target watch"
mkdir -p targets/workout
cp template targets/workout/${file}
`,
    { mode: 0o755 }
  );
  execFileSync(process.execPath, [cli, 'init'], {
    cwd: root,
    env: { ...process.env, PATH: root + ':' + process.env.PATH },
  });
  const output = readFileSync(join(root, 'targets/workout', file), 'utf8');
  return extension === 'js' ? output : JSON.parse(output);
}

test('init scaffolds a watch display name and target-relative icon from the Expo app', (t) => {
  assert.deepEqual(init(t, { name: 'My App', icon: './assets/app icon.png' }), {
    type: 'watch',
    entitlements: {},
    displayName: 'My App',
    icon: '../../assets/app icon.png',
  });
});

test('init fills only missing fields and preserves remote icons and JS configs', (t) => {
  const expo = { name: 'Phone', icon: 'https://example.org/icon.png' };
  assert.deepEqual(init(t, expo, { displayName: 'Workout' }), {
    type: 'watch',
    entitlements: {},
    displayName: 'Workout',
    icon: expo.icon,
  });
  assert.equal(init(t, expo, { icon: './watch.png' }).icon, './watch.png');
  assert.deepEqual(init(t, {}), { type: 'watch', entitlements: {} });
  assert.equal(
    init(t, expo, {}, 'js'),
    'module.exports = {"type":"watch","entitlements":{}}'
  );
});
