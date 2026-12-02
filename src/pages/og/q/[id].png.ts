import type { APIRoute } from 'astro';
import { questionCard } from '../../../lib/card';
import { config } from '../../../lib/config';
import { getQuestionPage } from '../../../lib/db';

// The link-preview image for one question. Only public questions get a card, so nothing
// from the review queue can leak through a guessed address.
export const GET: APIRoute = async ({ params }) => {
  const id = Number(params.id);
  if (!Number.isSafeInteger(id) || id <= 0) {
    return new Response('Not found', { status: 404 });
  }
  const data = await getQuestionPage(id);
  if (!data) {
    return new Response('Not found', { status: 404 });
  }

  let { question } = data;
  // A merged question's card is its target's, so shared old links still show the right count.
  if (question.status === 'merged' && question.merged_into_id) {
    const target = await getQuestionPage(question.merged_into_id);
    if (!target) return new Response('Not found', { status: 404 });
    question = target.question;
  }

  const address = `${config.siteUrl.replace(/^https?:\/\//, '')}/q/${question.id}`;
  return questionCard({ question: question.text, count: question.backing_count, address });
};
