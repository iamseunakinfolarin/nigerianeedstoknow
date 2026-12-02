import type { APIRoute } from 'astro';
import { homeCard } from '../../lib/card';
import { config } from '../../lib/config';

// The link-preview image for the home page and any page without its own card.
export const GET: APIRoute = async () => homeCard(config.siteUrl.replace(/^https?:\/\//, ''));
