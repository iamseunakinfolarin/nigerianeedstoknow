import type { APIRoute } from 'astro';
import { getQuestionCount } from '../../../../lib/db';

// Live count for one question, in the same shape as /api/counts. Cached for 15 seconds.
export const GET: APIRoute = async ({ params }) => {
  const id = Number(params.id);
  if (!Number.isSafeInteger(id) || id <= 0) {
    return Response.json({ error: 'not found' }, { status: 404 });
  }
  const data = await getQuestionCount(id);
  if (!data) {
    return Response.json({ error: 'not found' }, { status: 404 });
  }
  return Response.json({
    counts: { [data.id]: data.count },
    frozen: data.frozen ? [data.id] : [],
    updated_at: data.updated_at,
  });
};
