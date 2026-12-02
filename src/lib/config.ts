import { env } from 'cloudflare:workers';

type Env = Record<string, string | undefined>;

function read(name: string, fallback?: string): string {
  const value = (env as unknown as Env)[name] ?? fallback;
  if (!value) {
    throw new Error(`Missing setting ${name}. Set it in wrangler.jsonc, .dev.vars or as a secret.`);
  }
  return value;
}

export const config = {
  get siteUrl() {
    return read('SITE_URL', 'https://nigeriawantstoknow.ng').replace(/\/$/, '');
  },
  get supabaseUrl() {
    return read('SUPABASE_URL');
  },
  get supabasePublishableKey() {
    return read('SUPABASE_PUBLISHABLE_KEY');
  },
  /** Server only. Never send to the browser. */
  get supabaseSecretKey() {
    return read('SUPABASE_SECRET_KEY');
  },
  get turnstileSiteKey() {
    return read('TURNSTILE_SITE_KEY');
  },
  /** Server only. */
  get turnstileSecretKey() {
    return read('TURNSTILE_SECRET_KEY');
  },
};
