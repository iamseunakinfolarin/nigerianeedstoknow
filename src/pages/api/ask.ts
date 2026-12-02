import type { APIRoute } from 'astro';
import { serverDb } from '../../lib/db';
import { deviceHash, networkPrefix } from '../../lib/device';
import { verifyTurnstile } from '../../lib/turnstile';

// Suggest a question. It goes to the moderation queue; nothing is public until approved.
export const POST: APIRoute = async ({ request, cookies, url, clientAddress }) => {
  let body: { race_id?: unknown; text?: unknown; language?: unknown; turnstile?: unknown };
  try {
    body = await request.json();
  } catch {
    return Response.json({ ok: false, reason: 'bad_request' }, { status: 400 });
  }

  const raceId = Number(body.race_id);
  if (!Number.isSafeInteger(raceId) || raceId <= 0 || typeof body.text !== 'string') {
    return Response.json({ ok: false, reason: 'bad_request' }, { status: 400 });
  }
  if (!(await verifyTurnstile(body.turnstile))) {
    return Response.json({ ok: false, reason: 'bot_check' }, { status: 403 });
  }

  const device = await deviceHash(cookies, url);
  const { data, error } = await serverDb().rpc('submit_question', {
    p_race_id: raceId,
    p_text: body.text.slice(0, 1000),
    p_language: body.language === 'pcm' ? 'pcm' : 'en',
    p_device: device,
    p_ip: networkPrefix(clientAddress),
  });
  if (error) {
    console.error('submit_question failed', error.message);
    return Response.json({ ok: false, reason: 'error' }, { status: 500 });
  }
  return Response.json(data, { headers: { 'cache-control': 'no-store' } });
};
