// Run by Xcode for physical Debug builds only. Keep machine-specific values
// in the built watch app so they never get checked into the target sources.
const { execFileSync } = require('node:child_process');
const { writeFileSync } = require('node:fs');
const { networkInterfaces } = require('node:os');
const { join } = require('node:path');

const [, , destination, bundleName] = process.argv;
const hosts = [];
try {
  const name = execFileSync('scutil', ['--get', 'LocalHostName'], {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'ignore'],
  }).trim();
  if (name) hosts.push(name + '.local');
} catch {
  // LocalHostName can be unset.
}

// Include the LAN address for networks where .local names don't resolve.
for (const [name, addresses] of Object.entries(networkInterfaces())) {
  if (!/^en\d+$/.test(name)) continue;
  const lan = addresses?.find(
    (a) =>
      a.family === 'IPv4' && !a.internal && !a.address.startsWith('169.254.')
  );
  if (lan) hosts.push(lan.address);
}

const port = Number(process.env.RCT_METRO_PORT) || 8081;
writeFileSync(
  join(destination, 'RNWDevServer.json'),
  JSON.stringify({ hosts, port, bundleName })
);
