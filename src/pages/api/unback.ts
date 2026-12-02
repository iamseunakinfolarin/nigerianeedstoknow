import type { APIRoute } from 'astro';
import { serverDb } from '../../lib/db';
import { deviceHash } from '../../lib/device';

// Remove this device's name from a question (until handover, and not while frozen).
export const POST: APIRoute = async ({ request, cookies, url }) => {
  let body: { question_id?: unknown };
  try {
    body = await request.json();
  } catch {
    return Response.json({ ok: false, reason: 'bad_request' }, { status: 400 });
  }
  const questionId = Number(body.question_id);
  if (!Number.isSafeInteger(questionId) || questionId <= 0) {
    return Response.json({ ok: false, reason: 'bad_request' }, { status: 400 });
  }

  const device = await deviceHash(cookies, url, false);
  if (!device) {
    return Response.json({ ok: false, reason: 'not_backed', backed: [] });
  }

  const { data, error } = await serverDb().rpc('remove_backing', {
    p_question_id: questionId,
    p_device: device,
  });
  if (error) {
    console.error('remove_backing failed', error.message);
    return Response.json({ ok: false, reason: 'error' }, { status: 500 });
  }
  return Response.json(data, { headers: { 'cache-control': 'no-store' } });
};
