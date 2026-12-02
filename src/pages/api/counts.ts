import type { APIRoute } from 'astro';
import { getLiveCounts } from '../../lib/db';

// Live counts for a race's top questions. Cached at the edge for 15 seconds
// (see routeRules), so thousands of open pages cost the database one call.
export const GET: APIRoute = async ({ url }) => {
  const race = Number(url.searchParams.get('race'));
  if (!Number.isSafeInteger(race) || race <= 0) {
    return Response.json({ error: 'race is required' }, { status: 400 });
  }
  return Response.json(await getLiveCounts(race));
};
