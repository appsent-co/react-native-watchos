import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import {
  cpSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const example = fileURLToPath(new URL('../example/', import.meta.url));
const require = createRequire(join(example, 'package.json'));

test('prebuild generates app and library specs with RN 0.88 script exports', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'rnw-prebuild-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const name of [
    'app.json',
    'package.json',
    'src/specs',
    'targets/watch',
  ]) {
    cpSync(join(example, name), join(root, name), { recursive: true });
  }
  const modules = join(root, 'node_modules');
  for (const name of [
    'expo',
    '@bacons/apple-targets',
    '@appsent-co/react-native-watchos',
  ]) {
    mkdirSync(dirname(join(modules, name)), { recursive: true });
    symlinkSync(join(example, 'node_modules', name), join(modules, name));
  }

  // Run the installed RN tools with the newer package export mapping.
  const rn = dirname(require.resolve('react-native/package.json'));
  const fixture = join(modules, 'react-native');
  mkdirSync(join(fixture, 'node_modules/@react-native'), { recursive: true });
  const pkg = require('react-native/package.json');
  writeFileSync(
    join(fixture, 'package.json'),
    JSON.stringify({
      ...pkg,
      exports: { ...pkg.exports, './scripts/*': './scripts/*.js' },
    })
  );
  symlinkSync(join(rn, 'scripts'), join(fixture, 'scripts'));
  symlinkSync(
    dirname(
      require.resolve('@react-native/codegen/package.json', { paths: [rn] })
    ),
    join(fixture, 'node_modules/@react-native/codegen')
  );

  execFileSync(
    process.execPath,
    [join(modules, 'expo/bin/cli'), 'prebuild', '-p', 'ios', '--no-install'],
    {
      cwd: root,
      env: {
        ...process.env,
        CI: '1',
        EXPO_OFFLINE: '1',
        EXPO_NO_TELEMETRY: '1',
      },
    }
  );
  const pbxproj = join(root, 'ios/watchosexample.xcodeproj/project.pbxproj');
  const project = readFileSync(pbxproj, 'utf8');
  assert.match(project, /WatchAppSpecs-generated\.mm in Sources/);
  assert.match(project, /RNWatchConnectivitySpec-generated\.mm in Sources/);

  // Simulate upgrading an existing project whose comments were rewritten
  // by apple-targets, then rerun the same finalized mods without --clean.
  writeFileSync(
    pbxproj,
    project
      .replaceAll('[RNW-CODEGEN] ', '')
      .replace('build/xcframework/hermesc', 'sdks/hermesc/osx-bin/hermesc')
  );
  const plugin = require('@appsent-co/react-native-watchos');
  const config = plugin({ _internal: { projectRoot: root } });
  await config.mods.ios.finalized({
    modRequest: { projectRoot: root, platformProjectRoot: join(root, 'ios') },
  });
  const updated = readFileSync(pbxproj, 'utf8');
  assert.match(updated, /build\/xcframework\/hermesc/);
  assert.doesNotMatch(updated, /sdks\/hermesc/);
  assert.equal(updated.match(/name = "\[RNW\] Bundle/g)?.length, 1);
  assert.equal(
    updated.match(/path = "?build\/generated\/watchos-codegen/g)?.length,
    2
  );
});
