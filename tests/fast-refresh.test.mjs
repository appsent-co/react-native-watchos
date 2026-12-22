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
  const refresh = runModule('refresh', globals, () => ({
    injectIntoGlobalHook: () => events.push('hook'),
  }));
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
