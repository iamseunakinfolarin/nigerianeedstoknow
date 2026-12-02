import { peopleAsking } from './format';

export function questionUrl(siteUrl: string, id: number): string {
  return `${siteUrl}/q/${id}`;
}

/** The message people send: the question, the count, and an invitation. */
export function shareMessage(question: string, count: number): string {
  return `Nigeria wants to know: "${question}"\n${peopleAsking(count)}. Add your name:`;
}

export function shareLinks(url: string, question: string, count: number) {
  const message = shareMessage(question, count);
  return {
    whatsapp: `https://wa.me/?text=${encodeURIComponent(`${message}\n${url}`)}`,
    x: `https://x.com/intent/tweet?text=${encodeURIComponent(message)}&url=${encodeURIComponent(url)}&hashtags=NigeriaWantsToKnow`,
    facebook: `https://www.facebook.com/sharer/sharer.php?u=${encodeURIComponent(url)}`,
  };
}
