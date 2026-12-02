import type { APIRoute } from 'astro';
import { findSimilar } from '../../lib/db';

// Published questions similar to what someone is typing on the ask page.
export const GET: APIRoute = async ({ url }) => {
  const race = Number(url.searchParams.get('race'));
  const q = (url.searchParams.get('q') ?? '').slice(0, 200);
  if (!Number.isSafeInteger(race) || race <= 0) {
    return Response.json({ error: 'race is required' }, { status: 400 });
  }
  if (q.trim().length < 4) {
    return Response.json({ questions: [] });
  }
  return Response.json({ questions: await findSimilar(race, q, 5) });
};
