import { config } from './config';

const isLocal = (url: string) => /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(url);

/**
 * Checks a Cloudflare Turnstile token on the server. The visitor's IP is not sent.
 *
 * For local development only, TURNSTILE_SECRET_KEY=dev-bypass accepts the token
 * "dev-bypass". That setting is refused unless the site itself is running on localhost.
 */
export async function verifyTurnstile(token: unknown): Promise<boolean> {
  if (typeof token !== 'string' || token.length === 0 || token.length > 2048) return false;

  const secret = config.turnstileSecretKey;
  if (secret === 'dev-bypass') {
    return isLocal(config.siteUrl) && token === 'dev-bypass';
  }

  const body = new FormData();
  body.append('secret', secret);
  body.append('response', token);
  try {
    const res = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
      method: 'POST',
      body,
    });
    const data = (await res.json()) as { success?: boolean };
    return data.success === true;
  } catch {
    return false;
  }
}
