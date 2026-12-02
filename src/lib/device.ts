import type { AstroCookies } from 'astro';

// A device is a random token in a cookie. No fingerprinting. The server only ever sends
// the token's SHA-256 to the database. The cookie is set only by the endpoints that add
// names or questions, so public pages stay cacheable for everyone.

const COOKIE = 'nwtk_device';
const ONE_YEAR = 60 * 60 * 24 * 365;

function randomToken(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('');
}

/** The device's token hash, creating the device cookie if this is its first action. */
export async function deviceHash(cookies: AstroCookies, url: URL, create = true): Promise<string | null> {
  let token = cookies.get(COOKIE)?.value;
  if (!token || !/^[0-9a-f]{64}$/.test(token)) {
    if (!create) return null;
    token = randomToken();
    cookies.set(COOKIE, token, {
      path: '/',
      maxAge: ONE_YEAR,
      httpOnly: true,
      secure: url.protocol === 'https:',
      sameSite: 'lax',
    });
  }
  return sha256Hex(token);
}

/**
 * The network prefix of an address: /24 for IPv4, /48 for IPv6. The database hashes it
 * with a daily salt and cuts it again, so a full address is never stored.
 */
export function networkPrefix(ip: string | undefined): string {
  if (!ip) return '127.0.0.0/24';
  if (ip.includes('.') && !ip.includes(':')) {
    const parts = ip.split('.');
    if (parts.length === 4) return `${parts[0]}.${parts[1]}.${parts[2]}.0/24`;
  }
  if (ip.includes(':')) {
    const v4 = ip.match(/(\d+\.\d+\.\d+)\.\d+$/);
    if (v4) return `${v4[1]}.0/24`; // IPv4-mapped IPv6
    const [head] = ip.split('::');
    const groups = head.split(':').filter(Boolean);
    while (groups.length < 3) groups.push('0');
    return `${groups.slice(0, 3).join(':')}::/48`;
  }
  return '127.0.0.0/24';
}
