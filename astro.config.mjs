// @ts-check
import { defineConfig } from 'astro/config';
import cloudflare from '@astrojs/cloudflare';
import { cacheCloudflare } from '@astrojs/cloudflare/cache';

// Public pages are cached at Cloudflare's edge in front of the Worker, so most views
// never run our code or touch the database. Nothing cached here varies by visitor:
// "you're asking this" state lives in the visitor's browser.
const page = { maxAge: 30, swr: 60 };
const counts = { maxAge: 15, swr: 15 };
const staticPage = { maxAge: 3600, swr: 86400 };

export default defineConfig({
  site: 'https://nigeriawantstoknow.ng',
  output: 'server',
  // No image processing: the site has no images to transform, and Cloudflare Images can be paid.
  adapter: cloudflare({ imageService: 'passthrough' }),
  session: false,
  cache: { provider: cacheCloudflare() },
  routeRules: {
    '/': page,
    '/q/[id]': page,
    '/search': page,
    // Cards cost real processor time to draw, so the edge keeps them longer than pages.
    '/og/q/[id].png': { maxAge: 300, swr: 3600 },
    '/og/home.png': { maxAge: 86400, swr: 86400 },
    '/api/counts': counts,
    '/api/questions/[id]/count': counts,
    '/api/similar': { maxAge: 60, swr: 60 },
    '/ask': staticPage,
    '/rules': staticPage,
    '/how-counting-works': staticPage,
    '/about': staticPage,
    '/partners': staticPage,
    '/privacy': staticPage,
  },
  build: {
    // One request per page on slow networks: CSS is small, so it goes inline.
    inlineStylesheets: 'always',
  },
  security: { checkOrigin: true },
  devToolbar: { enabled: false },
});
