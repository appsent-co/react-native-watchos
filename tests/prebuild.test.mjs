import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import {
  cpSync,
  existsSync,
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
const plugin = require('@appsent-co/react-native-watchos');
const { XcodeProject } = createRequire(
  require.resolve('@bacons/apple-targets/package.json')
)('@bacons/xcode');

test('plugin order allows indirect apple-targets but rejects reversed entries', () => {
  const configure = (plugins) =>
    plugin({ _internal: { projectRoot: example }, plugins });
  const watch = '@appsent-co/react-native-watchos';
  assert.doesNotThrow(() =>
    configure(['@appsent-co/react-native-widget', [watch, {}]])
  );
  assert.doesNotThrow(() => configure([watch]));
  assert.throws(
    () => configure([watch, ['@bacons/apple-targets', {}]]),
    /must come AFTER "@bacons\/apple-targets"/
  );
});

function assertPodsExcludedFromWatch(pbxproj) {
  const project = XcodeProject.open(pbxproj);
  const watch = project.rootObject.props.targets.find(
    (target) => target.props.name === 'watch'
  );
  const [group] = watch.props.fileSystemSynchronizedGroups;
  const excludedFrom = group.props.exceptions.flatMap(({ props }) =>
    props.membershipExceptions
      .filter((file) => file === 'pods.rb')
      .map(() => props.target.props.name)
  );
  assert.deepEqual(excludedFrom, ['watch']);
}

function checkDebugBuildPhase(root, pbxproj) {
  const project = XcodeProject.open(pbxproj);
  const watch = project.rootObject.props.targets.find(
    (target) => target.props.name === 'watch'
  );
  const phase = watch.props.buildPhases.find((phase) =>
    phase.props.name?.startsWith('[RNW] Bundle')
  );
  assert.equal(Number(phase.props.alwaysOutOfDate), 1);
  const bin = join(root, 'bin');
  mkdirSync(bin);
  symlinkSync(process.execPath, join(bin, 'node'));
  writeFileSync(join(root, 'index.watchos.tsx'), '');
  writeFileSync(join(bin, 'scutil'), '#!/bin/sh\necho build-mac\n', {
    mode: 0o755,
  });
  writeFileSync(join(bin, 'npx'), '#!/bin/sh\necho "$@" > export-args\n', {
    mode: 0o755,
  });
  const build = (platform) =>
    execFileSync('/bin/sh', ['-c', phase.props.shellScript], {
      cwd: root,
      env: {
        PATH: bin + ':' + process.env.PATH,
        NODE_BINARY: join(bin, 'node'),
        PROJECT_DIR: join(root, 'ios'),
        CONFIGURATION: 'Debug',
        CONFIGURATION_BUILD_DIR: join(root, 'out'),
        UNLOCALIZED_RESOURCES_FOLDER_PATH: 'Watch.app',
        PLATFORM_NAME: platform,
        RCT_METRO_PORT: '8181',
      },
    });
  const manifest = join(root, 'out/Watch.app/RNWDevServer.json');
  build('watchsimulator');
  assert.ok(!existsSync(manifest));
  assert.ok(!existsSync(join(root, 'export-args')));
  build('watchos');
  const device = JSON.parse(readFileSync(manifest, 'utf8'));
  assert.equal(device.hosts[0], 'build-mac.local');
  assert.equal(device.port, 8181);
  assert.equal(device.bundleName, 'main');
  const args = readFileSync(join(root, 'export-args'), 'utf8');
  assert.match(args, /expo export:embed --platform watchos/);
  assert.match(
    args,
    /Watch.app\/main.jsbundle --dev true --minify false --bytecode false --assets-dest/
  );
}

test('prebuild generates specs with RN 0.88 script exports and excludes pods.rb', async (t) => {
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
  // Give the phone target its own exception set in the watch folder.
  mkdirSync(join(root, 'targets/watch/_shared'), { recursive: true });
  writeFileSync(join(root, 'targets/watch/_shared/Shared.swift'), '');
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
  // CocoaPods refuses an app and a watch app that don't both use frameworks.
  const pods = readFileSync(join(root, 'targets/watch/pods.rb'), 'utf8');
  assert.match(pods, /podfile_properties\['ios\.useFrameworks'\]/);
  assert.match(
    pods,
    /^use_frameworks! :linkage => linkage\.to_sym if linkage$/m
  );
  const pbxproj = join(root, 'ios/watchosexample.xcodeproj/project.pbxproj');
  const project = readFileSync(pbxproj, 'utf8');
  assert.match(project, /WatchAppSpecs-generated\.mm in Sources/);
  assert.match(project, /RNWatchConnectivitySpec-generated\.mm in Sources/);
  assertPodsExcludedFromWatch(pbxproj);
  checkDebugBuildPhase(root, pbxproj);

  // Simulate upgrading an existing project whose comments were rewritten
  // by apple-targets, then rerun the same finalized mods without --clean.
  writeFileSync(
    pbxproj,
    project
      .replaceAll('[RNW-CODEGEN] ', '')
      .replace('build/xcframework/hermesc', 'sdks/hermesc/osx-bin/hermesc')
  );
  const config = plugin({ _internal: { projectRoot: root } });
  const finalize = () =>
    config.mods.ios.finalized({
      modRequest: { projectRoot: root, platformProjectRoot: join(root, 'ios') },
    });
  await finalize();
  const updated = readFileSync(pbxproj, 'utf8');
  assert.match(updated, /build\/xcframework\/hermesc/);
  assert.doesNotMatch(updated, /sdks\/hermesc/);
  assert.equal(updated.match(/name = "\[RNW\] Bundle/g)?.length, 1);
  assertPodsExcludedFromWatch(pbxproj);
  assert.equal(
    updated.match(/path = "?build\/generated\/watchos-codegen/g)?.length,
    2
  );

  // An existing bundle script can be current but still lack the exclusion.
  writeFileSync(pbxproj, updated.replace(/"?pods\.rb"?,/, ''));
  await finalize();
  assertPodsExcludedFromWatch(pbxproj);
});
