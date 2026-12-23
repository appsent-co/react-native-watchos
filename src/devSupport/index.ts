// Older watch entries also import this module explicitly before the renderer.
import '../polyfills';
import type { DevServer } from './devServer';

declare const __DEV__: boolean;
declare const require: (id: string) => unknown;

// Metro drops the client from production bundles. Static bundles have no server.
if (typeof __DEV__ !== 'undefined' && __DEV__) {
  const dev = (globalThis as { __RNW_DEV_SERVER?: DevServer }).__RNW_DEV_SERVER;
  if (dev) {
    const { install } = require('./refresh') as typeof import('./refresh');
    install(dev);
  }
}
