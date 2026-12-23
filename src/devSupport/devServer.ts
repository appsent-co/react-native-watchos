export interface DevServer {
  host: string;
  port: number;
  entry: string;
  scheme: 'http' | 'https';
  relay?: boolean;
}

export function devServerOrigin(dev: DevServer): string {
  const host =
    dev.host.includes(':') && !dev.host.startsWith('[')
      ? `[${dev.host}]`
      : dev.host;
  const defaultPort = dev.scheme === 'https' ? 443 : 80;
  const port = dev.port === defaultPort ? '' : `:${dev.port}`;
  return `${dev.scheme}://${host}${port}`;
}
