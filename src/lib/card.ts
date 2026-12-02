import { ImageResponse } from '@cf-wasm/og/workerd';
import { interExtraBold, interMedium } from './fonts.generated';
import { formatCount } from './format';

// Link-preview images (1200 x 630): what WhatsApp, X and Facebook show when a question is
// shared. Plain objects instead of JSX so no React runtime is bundled.

const WIDTH = 1200;
const HEIGHT = 630;

const GREEN = '#0a6b4b';
const DARK = '#06402d';
const MINT = '#bfe8d5';
const WHITE = '#ffffff';
const GOLD = '#ffd866';

type Node = { type: string; props: Record<string, unknown> };
const el = (type: string, style: Record<string, unknown>, children?: unknown, extra: Record<string, unknown> = {}): Node => ({
  type,
  props: { style, children, ...extra },
});
const row = (style: Record<string, unknown>, children: unknown) => el('div', { display: 'flex', ...style }, children);
const text = (style: Record<string, unknown>, value: string) => el('div', { display: 'flex', ...style }, value);

const MARK = `data:image/svg+xml,${encodeURIComponent(
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><path d="M16 2.5C8.54 2.5 2.5 7.9 2.5 14.56c0 3.78 1.95 7.15 5 9.37L6.2 29.5l6.36-3.37c1.1.22 2.25.34 3.44.34 7.46 0 13.5-5.4 13.5-11.91S23.46 2.5 16 2.5Z" fill="#fff"/><path d="M12.6 11.4a3.55 3.55 0 1 1 5.22 3.13c-1.13.6-1.82 1.36-1.82 2.45v.62" fill="none" stroke="#0a6b4b" stroke-width="2.5" stroke-linecap="round"/><circle cx="16" cy="21.4" r="1.6" fill="#0a6b4b"/></svg>`,
)}`;

function header(): Node {
  return row({ alignItems: 'center', gap: 16 }, [
    el('img', { width: 52, height: 52 }, undefined, { src: MARK, width: 52, height: 52 }),
    text({ fontSize: 34, fontWeight: 800, color: WHITE, letterSpacing: -0.5 }, 'Nigeria Wants to Know'),
  ]);
}

/** Bigger type for short questions, smaller for long ones, so nothing is cut off. */
export function questionFontSize(length: number): number {
  if (length <= 60) return 76;
  if (length <= 100) return 64;
  if (length <= 140) return 52;
  return 42;
}

function frame(children: Node[]): Node {
  return el(
    'div',
    {
      display: 'flex',
      flexDirection: 'column',
      justifyContent: 'space-between',
      width: WIDTH,
      height: HEIGHT,
      padding: '48px 64px',
      background: `linear-gradient(135deg, ${GREEN} 0%, ${DARK} 100%)`,
      fontFamily: 'Inter',
    },
    children,
  );
}

function options(): ConstructorParameters<typeof ImageResponse>[1] {
  return {
    width: WIDTH,
    height: HEIGHT,
    format: 'png',
    fonts: [
      { name: 'Inter', data: interMedium(), weight: 500, style: 'normal' },
      { name: 'Inter', data: interExtraBold(), weight: 800, style: 'normal' },
    ],
    headers: {
      // The image library defaults to caching for a year, which would freeze the count.
      // Cards refresh every 5 minutes; the edge also follows routeRules in astro.config.mjs.
      'content-type': 'image/png',
      'cache-control': 'public, max-age=300, stale-while-revalidate=3600',
    },
  };
}

export interface QuestionCard {
  question: string;
  count: number;
  /** Address shown at the bottom, without the scheme, e.g. "nigeriawantstoknow.ng/q/12". */
  address: string;
}

export async function questionCard({ question, count, address }: QuestionCard): Promise<Response> {
  const tree = frame([
    header(),
    row({ flexDirection: 'column', gap: 14 }, [
      text({ fontSize: 30, fontWeight: 500, color: MINT }, 'Nigeria wants to know:'),
      text(
        { fontSize: questionFontSize(question.length), fontWeight: 800, color: WHITE, lineHeight: 1.12, letterSpacing: -1.5 },
        question,
      ),
    ]),
    row({ alignItems: 'flex-end', justifyContent: 'space-between' }, [
      row({ flexDirection: 'column' }, [
        text({ fontSize: 92, fontWeight: 800, color: GOLD, lineHeight: 1, letterSpacing: -3 }, formatCount(count)),
        text({ fontSize: 32, fontWeight: 500, color: WHITE, marginTop: 6 }, count === 1 ? 'person is asking' : 'people are asking'),
      ]),
      row({ flexDirection: 'column', alignItems: 'flex-end', gap: 12 }, [
        row({ background: WHITE, color: GREEN, borderRadius: 999, padding: '14px 30px', fontSize: 32, fontWeight: 800 }, 'Add your name'),
        text({ fontSize: 26, fontWeight: 500, color: MINT }, address),
      ]),
    ]),
  ]);
  return ImageResponse.async(tree as never, options());
}

export async function homeCard(address: string): Promise<Response> {
  const tree = frame([
    header(),
    row({ flexDirection: 'column' }, [
      text({ fontSize: 84, fontWeight: 800, color: WHITE, lineHeight: 1.05, letterSpacing: -2.5 }, 'Ask the 2027 candidates.'),
      text({ fontSize: 84, fontWeight: 800, color: WHITE, lineHeight: 1.05, letterSpacing: -2.5 }, 'Add your name.'),
      text({ fontSize: 84, fontWeight: 800, color: GOLD, lineHeight: 1.05, letterSpacing: -2.5 }, 'See who answers.'),
    ]),
    row({ alignItems: 'center', justifyContent: 'space-between' }, [
      text({ fontSize: 30, fontWeight: 500, color: MINT }, 'Run by the GrassRoot News Project'),
      text({ fontSize: 30, fontWeight: 800, color: WHITE }, address),
    ]),
  ]);
  return ImageResponse.async(tree as never, options());
}
