import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { readFileSync } from 'node:fs';
import { setImmediate } from 'node:timers/promises';
import test from 'node:test';
import vm from 'node:vm';
import ts from 'typescript';
import { createRefreshHandler } from '../plugin/src/watchRefresh.js';

function request(handler, query) {
  const req = {
    url: '/__watchos_refresh?' + query,
    headers: { host: 'localhost:8082' },
    socket: {},
  };
  const res = Object.assign(new EventEmitter(), {
    status: 200,
    setHeader() {},
    writeHead(status) {
      this.status = status;
      return this;
    },
    end(text) {
      this.body = text && JSON.parse(text);
      this.emit('close');
    },
  });
  return handler(req, res).then(() => res);
}

test('watch HTTP polls deliver ordered, replayable updates and expire idle Metro clients', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let send;
  let disconnected = false;
  const handler = createRefreshHandler(() => ({
    async onClientConnect(url, reply) {
      send = (type, body) => reply(JSON.stringify({ type, body }));
      return {};
    },
    async onClientMessage(client, raw) {
      assert.deepEqual(JSON.parse(raw), {
        type: 'register-entrypoints',
        entryPoints: [
          'http://localhost:8082/hot?bundleEntry=example%2Findex.watchos.bundle&platform=watchos',
        ],
      });
      send('update', { revisionId: 'initial' });
      send('bundle-registered');
    },
    onClientDisconnect() {
      disconnected = true;
    },
  }));

  const first = await request(handler, 'entry=example%2Findex.watchos');
  const { id, cursor } = first.body;
  const poll = (after) => request(handler, `id=${id}&after=${after}`);
  const waiting = await poll(cursor);
  assert.equal(waiting.body, undefined);
  send('update', { revisionId: 'a' });
  assert.equal(waiting.body.messages[0].body.revisionId, 'a');
  send('update', { revisionId: 'b' });
  const replay = await poll(cursor);
  assert.deepEqual(
    replay.body.messages.map((m) => m.body.revisionId),
    ['a', 'b']
  );
  const heartbeat = await poll(replay.body.cursor);
  t.mock.timers.tick(25000);
  assert.deepEqual(heartbeat.body.messages, []);
  assert.equal(disconnected, false);
  t.mock.timers.tick(60000);
  assert.equal(disconnected, true);
  assert.equal((await poll(heartbeat.body.cursor)).status, 410);
});

test('relay polls return heartbeats within the phone reply window', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const handler = createRefreshHandler(() => ({
    async onClientConnect() {},
    async onClientMessage(client, raw, send) {
      send(JSON.stringify({ type: 'bundle-registered' }));
    },
    onClientDisconnect() {},
  }));
  const first = await request(handler, 'relay=1&entry=index.watchos');
  t.mock.timers.tick(4000);
  assert.equal(first.body.cursor, 0);
  const next = await request(handler, `relay=1&id=${first.body.id}&after=0`);
  t.mock.timers.tick(4000);
  assert.deepEqual(next.body, first.body);
});

// Run the actual watch bootstrap with a fake HTTP transport and no DOM.
function runModule(name, globals, require) {
  const source = readFileSync(
    new URL(`../src/devSupport/${name}.ts`, import.meta.url),
    'utf8'
  );
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: {
      target: ts.ScriptTarget.ES2022,
      module: ts.ModuleKind.CommonJS,
    },
  });
  const exports = {};
  vm.runInNewContext(outputText, { ...globals, require, exports });
  return exports;
}

test('release and static entries only load polyfills', () => {
  for (const globals of [
    { __DEV__: false, __RNW_DEV_SERVER: {} },
    { __DEV__: true },
    {},
  ]) {
    const imports = [];
    runModule('index', globals, (name) => imports.push(name));
    assert.deepEqual(imports, ['../polyfills']);
  }
});

test('Fast Refresh and assets share the Metro origin without default ports', () => {
  const { devServerOrigin } = runModule('devServer');
  for (const [scheme, host, port, origin] of [
    ['https', 'tunnel.example', 443, 'https://tunnel.example'],
    ['http', 'local', 80, 'http://local'],
    ['http', '127.0.0.1', 8081, 'http://127.0.0.1:8081'],
    ['https', '::1', 8443, 'https://[::1]:8443'],
  ]) {
    const dev = { scheme, host, port, entry: 'index.watchos' };
    const globals = { __DEV__: true, __RNW_DEV_SERVER: dev };
    const { resolveAssetSource } = runModule(
      '../resolveAssetSource',
      globals,
      (id) =>
        id === './devSupport/devServer'
          ? { devServerOrigin }
          : {
              getAssetByID: () => ({
                httpServerLocation: '/assets',
                name: 'logo',
                type: 'png',
                hash: 'abc',
                scales: [1],
              }),
            }
    );
    assert.equal(devServerOrigin(dev), origin);
    assert.equal(
      resolveAssetSource(1).uri,
      origin + '/assets/logo.png?platform=watchos&hash=abc'
    );
  }
});

test('embedded and relayed Debug bundles use assets from the watch app', () => {
  for (const dev of [undefined, { relay: true }]) {
    const assets = runModule(
      '../resolveAssetSource',
      { __DEV__: true, __RNW_DEV_SERVER: dev },
      (id) =>
        id === './devSupport/devServer'
          ? runModule('devServer')
          : {
              getAssetByID: () => ({
                httpServerLocation: '/assets/icons',
                name: 'watch',
                type: 'png',
                scales: [2],
              }),
            }
    );
    assert.equal(assets.resolveAssetSource(1).uri, 'assets/icons/watch@2x.png');
  }
});

test('the paired relay applies changes without a direct HTTP request', () => {
  const events = [];
  let deliver;
  const runtime = runModule(
    'refresh',
    {
      console: { error: (text) => events.push(text), warn() {} },
      __RNW_RELOAD: () => events.push('reload'),
      globalEvalWithSourceUrl(code) {
        if (code === 'broken') throw Error('invalid module');
        events.push(code);
      },
      fetch: () => events.push('unexpected direct poll'),
    },
    (name) => {
      if (name === './devServer') return runModule('devServer');
      if (name === 'react-refresh/runtime')
        return { injectIntoGlobalHook() {} };
      assert.equal(name, '../eventRegistry');
      return {
        installEventBridge() {},
        registerEventListener(event, listener) {
          assert.equal(event, '__RNW_METRO_UPDATE');
          deliver = listener;
        },
      };
    }
  );
  runtime.install({ relay: true, entry: 'index.watchos' });
  const update = (code) => ({
    type: 'update',
    body: {
      added: [{ module: [1, 'added'] }],
      modified: [{ module: [2, code] }],
    },
  });
  deliver({
    messages: [{ type: 'error', body: { message: 'syntax' } }, update('edit')],
  });
  deliver({ messages: [update('broken')] });
  deliver({ messages: [update('stale')] });
  assert.deepEqual(events, [
    'Fast Refresh: syntax',
    'added',
    'edit',
    'added',
    'Fast Refresh failed for module 2: Error: invalid module',
    'reload',
  ]);
});

test('Fast Refresh installs before React, applies added then changed modules, and reloads on an expired cursor', async () => {
  const events = [];
  const dev = {
    scheme: 'https',
    host: 'mac',
    port: 8082,
    entry: 'app/index.watchos',
  };
  const globals = {
    __DEV__: true,
    __RNW_DEV_SERVER: dev,
    __RNW_RELOAD: () => events.push('reload'),
    console: { warn() {} },
    globalEvalWithSourceUrl: (code) => events.push(code),
    async fetch(url, { method }) {
      events.push(method + ' ' + url);
      if (url.includes('after=')) return { status: 410 };
      return {
        status: 200,
        json: async () => ({
          id: 'watch',
          cursor: 2,
          messages: [
            {
              type: 'update',
              body: {
                added: [{ module: [3, 'new'] }],
                modified: [{ module: [4, 'changed'] }],
              },
            },
          ],
        }),
      };
    },
  };
  const refresh = runModule('refresh', globals, (name) =>
    name === './devServer'
      ? runModule('devServer')
      : { injectIntoGlobalHook: () => events.push('hook') }
  );
  runModule('index', globals, (name) => (name === './refresh' ? refresh : {}));
  await setImmediate();
  assert.deepEqual(events, [
    'hook',
    'POST https://mac:8082/__watchos_refresh?entry=app%2Findex.watchos',
    'new',
    'changed',
    'POST https://mac:8082/__watchos_refresh?id=watch&after=2',
    'reload',
  ]);
});
