import { devServerOrigin, type DevServer } from './devServer';

interface ModuleUpdate {
  module: [number | string, string];
  sourceURL: string;
}

type Message =
  | {
      type: 'update';
      body: { added: ModuleUpdate[]; modified: ModuleUpdate[] };
    }
  | { type: 'error'; body: { message?: string } };

interface Batch {
  id: string;
  cursor: number;
  messages: Message[];
}

declare const require: (id: string) => unknown;
const g = globalThis as unknown as {
  __METRO_GLOBAL_PREFIX__?: string;
  __RNW_RELOAD?: () => void;
  globalEvalWithSourceUrl?: (source: string, url: string) => void;
  console: { warn(text: string): void; error(text: string): void };
  fetch(
    url: string,
    options: { method: string }
  ): Promise<{
    status: number;
    json(): Promise<Batch>;
  }>;
  setTimeout(fn: () => void, ms: number): void;
  [key: string]: unknown;
};

export function install(dev: DevServer): void {
  const refresh = require('react-refresh/runtime') as {
    injectIntoGlobalHook(target: unknown): void;
  };
  refresh.injectIntoGlobalHook(globalThis);

  let stopped = false;
  function performFullRefresh(reason: string) {
    if (stopped) return;
    stopped = true;
    if (g.__RNW_RELOAD) {
      g.console.warn(`Fast Refresh: full reload (${reason})`);
      g.__RNW_RELOAD();
    } else {
      g.console.warn(
        'Fast Refresh needs a full reload. Shake the watch to reload.'
      );
    }
  }
  g[(g.__METRO_GLOBAL_PREFIX__ ?? '') + '__ReactRefresh'] = {
    ...refresh,
    performFullRefresh,
  };

  if (dev.relay) {
    // Swift owns the paired session and reassembles chunked Metro replies.
    const events =
      require('../eventRegistry') as typeof import('../eventRegistry');
    events.installEventBridge();
    events.registerEventListener('__RNW_METRO_UPDATE', (payload) => {
      if (!stopped) applyBatch(payload as Batch);
    });
    return;
  }

  const base = `${devServerOrigin(dev)}/__watchos_refresh?`;
  let query = 'entry=' + encodeURIComponent(dev.entry);
  let backoff = 500;

  async function poll(): Promise<void> {
    if (stopped) return;
    let batch: Batch;
    try {
      const response = await g.fetch(base + query, { method: 'POST' });
      if (response.status === 410) {
        performFullRefresh('Metro session expired');
        return;
      }
      if (response.status !== 200) {
        g.console.warn(
          'Fast Refresh unavailable. Check withWatchosMetro and reload.'
        );
        return;
      }
      batch = await response.json();
    } catch {
      // Metro can be temporarily unreachable while the watch is suspended.
      g.setTimeout(poll, backoff);
      backoff = Math.min(backoff * 2, 10000);
      return;
    }
    backoff = 500;
    query = `id=${encodeURIComponent(batch.id)}&after=${batch.cursor}`;
    applyBatch(batch);
    void poll();
  }

  function applyBatch(batch: Batch) {
    for (const message of batch.messages) {
      if (message.type === 'error') {
        g.console.error(
          'Fast Refresh: ' + (message.body.message ?? 'Metro error')
        );
        continue;
      }
      for (const {
        module: [id, code],
        sourceURL,
      } of [...message.body.added, ...message.body.modified]) {
        if (stopped) return;
        try {
          // Metro wraps each change in a module definition with its inverse
          // dependencies. Its runtime decides whether the tree can refresh.
          if (g.globalEvalWithSourceUrl) {
            g.globalEvalWithSourceUrl(code, sourceURL);
          } else {
            (0, eval)(code);
          }
        } catch (error) {
          g.console.error(`Fast Refresh failed for module ${id}: ${error}`);
          performFullRefresh('module evaluation failed');
          return;
        }
      }
    }
  }

  void poll();
}
