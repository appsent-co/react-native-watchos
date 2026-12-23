// Watch apps receive Metro's ordinary module updates via HTTP long polling.
// Keep the Metro client alive between polls so a save during delivery isn't lost.
const { randomUUID } = require('node:crypto');
const { createRequire } = require('node:module');

const POLL_MS = 25000;
// Keep the phone's HTTP wait shorter than an interactive WCSession reply.
const RELAY_POLL_MS = 4000;
const IDLE_MS = 60000;
const HISTORY_LIMIT = 16;

function createHmrServer(metro, config) {
  // Load the project's own Metro. Expo exposes the matching implementation
  // even with pnpm's isolated node_modules and no direct metro dependency.
  const paths = [config.projectRoot || process.cwd()];
  let entry;
  try {
    const expo = createRequire(require.resolve('expo/package.json', { paths }));
    entry = expo.resolve('@expo/metro/metro/HmrServer');
  } catch {
    entry = require.resolve('metro/private/HmrServer', { paths });
  }
  const { default: HmrServer } = require(entry);
  return new HmrServer(
    metro.getBundler(),
    metro.getCreateModuleId(),
    metro._config ?? config
  );
}

function createRefreshHandler(makeServer) {
  let server;
  const clients = new Map();

  async function subscribe(url) {
    const id = randomUUID();
    let cursor = 0;
    let registered = false;
    let wake;
    let expiry;
    const history = [];
    const send = (raw) => {
      const message = JSON.parse(raw);
      if (message.type === 'bundle-registered') registered = true;
      if (message.type !== 'update' && message.type !== 'error') return;
      history.push(message);
      if (history.length > HISTORY_LIMIT) history.shift();
      cursor++;
      wake?.();
    };

    const client = await server.onClientConnect('/hot', send);
    try {
      await server.onClientMessage(
        client,
        JSON.stringify({ type: 'register-entrypoints', entryPoints: [url] }),
        send
      );
      if (!registered) {
        throw new Error(history[0]?.body?.message ?? 'Unknown watch bundle');
      }
    } catch (error) {
      server.onClientDisconnect(client);
      throw error;
    }

    function poll(res, after, pollMs) {
      // A lost response can be replayed from the last acknowledged cursor.
      // A stale graph needs a fresh bundle, never a partial update.
      if (
        !Number.isSafeInteger(after) ||
        after < cursor - history.length ||
        after > cursor
      ) {
        res.writeHead(410).end();
        return;
      }
      clearTimeout(expiry);
      expiry = setTimeout(() => {
        clients.delete(id);
        server.onClientDisconnect(client);
      }, IDLE_MS);
      expiry.unref();

      wake?.();
      // Release acknowledged module source as soon as the watch polls again.
      history.splice(0, history.length - (cursor - after));
      function finish() {
        if (wake !== finish) return;
        wake = undefined;
        clearTimeout(timeout);
        if (res.destroyed) return;
        res.end(JSON.stringify({ id, cursor, messages: history }));
      }
      const timeout = setTimeout(finish, pollMs);
      wake = finish;
      res.once('close', finish);
      if (history.length || res.destroyed) finish();
    }
    clients.set(id, poll);
    return poll;
  }

  return async function refresh(req, res) {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Content-Type', 'application/json');
    try {
      const params = new URL(req.url, 'http://localhost').searchParams;
      const pollMs = params.get('relay') === '1' ? RELAY_POLL_MS : POLL_MS;
      const id = params.get('id');
      if (id) {
        const poll = clients.get(id);
        if (poll) poll(res, Number(params.get('after')), pollMs);
        else res.writeHead(410).end();
        return;
      }

      const entry = params.get('entry');
      if (
        !entry ||
        entry.includes('..') ||
        entry.includes('\0') ||
        /[\\?#]/.test(entry) ||
        entry.startsWith('/')
      ) {
        res.writeHead(400).end();
        return;
      }
      server ??= makeServer();
      // Metro strips the last extension when resolving an entry. Keep
      // .bundle here so index.watchos doesn't resolve to the phone graph.
      const origin = req.socket.encrypted ? 'https' : 'http';
      const url = new URL('/hot', `${origin}://${req.headers.host}`);
      url.searchParams.set('bundleEntry', entry + '.bundle');
      url.searchParams.set('platform', 'watchos');
      const poll = await subscribe(url.href);
      poll(res, 0, pollMs);
    } catch (error) {
      console.warn('[watchOS] Fast Refresh unavailable:', error.message);
      res.writeHead(503).end();
    }
  };
}

module.exports = { createHmrServer, createRefreshHandler };
