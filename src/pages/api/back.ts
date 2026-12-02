import type { APIRoute } from 'astro';
import { serverDb } from '../../lib/db';
import { deviceHash, networkPrefix } from '../../lib/device';
import { verifyTurnstile } from '../../lib/turnstile';

// Add this device's name to a question. The bot check happens here; one name per
// device, three per race, frozen and closed questions and network limits are all
// enforced inside the database.
export const POST: APIRoute = async ({ request, cookies, url, clientAddress }) => {
  let body: { question_id?: unknown; state?: unknown; turnstile?: unknown };
  try {
    body = await request.json();
  } catch {
    return Response.json({ ok: false, reason: 'bad_request' }, { status: 400 });
  }

  const questionId = Number(body.question_id);
  if (!Number.isSafeInteger(questionId) || questionId <= 0) {
    return Response.json({ ok: false, reason: 'bad_request' }, { status: 400 });
  }
  if (!(await verifyTurnstile(body.turnstile))) {
    return Response.json({ ok: false, reason: 'bot_check' }, { status: 403 });
  }

  const device = await deviceHash(cookies, url);
  const state = typeof body.state === 'string' && /^[A-Za-z]{2}$/.test(body.state) ? body.state : null;

  const { data, error } = await serverDb().rpc('add_backing', {
    p_question_id: questionId,
    p_device: device,
    p_ip: networkPrefix(clientAddress),
    p_state_code: state,
  });
  if (error) {
    console.error('add_backing failed', error.message);
    return Response.json({ ok: false, reason: 'error' }, { status: 500 });
  }
  return Response.json(data, { headers: { 'cache-control': 'no-store' } });
};
