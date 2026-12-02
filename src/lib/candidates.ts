import { config } from './config';
import { createClient } from '@supabase/supabase-js';

const db = () =>
  createClient(config.supabaseUrl, config.supabasePublishableKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });

export const LEVELS = [
  { type: 'presidential', label: 'President' },
  { type: 'senate', label: 'Senate' },
  { type: 'house_of_reps', label: 'House of Representatives' },
  { type: 'governorship', label: 'Governor' },
  { type: 'state_assembly', label: 'State House of Assembly' },
  { type: 'lga_chair', label: 'Local Government Chairman' },
] as const;

export interface CandidateCard {
  id: number; name: string; party: string; running_mate: string | null;
  is_incumbent: boolean; photo_url: string | null; single_questions: number;
}
export interface RaceRow {
  id: number; state_code: string | null; district: string | null;
  handover_at: string; status: string; candidates: CandidateCard[];
}
export interface LevelRow { type: string; races: RaceRow[] }

export interface QuestionBox { id: number; text: string; topic: string | null; status: string; backing_count: number }
export interface CandidatePage {
  candidate: CandidateCard & { bio: string | null; bio_source_url: string | null; photo_credit: string | null; disclosure_note: string | null };
  race: { id: number; type: string; state_code: string | null; district: string | null; handover_at: string; status: string };
  promises: { promise: string; made_on: string | null; source_url: string; source_name: string }[];
  shared: QuestionBox[];
  single: QuestionBox[];
}

async function rpc<T>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await db().rpc(fn, args);
  if (error) throw new Error(`${fn} failed: ${error.message}`);
  return data as T;
}

export const getCandidateRows = () => rpc<LevelRow[]>('candidate_rows');
export const getCandidatePage = (id: number) => rpc<CandidatePage | null>('candidate_page', { p_id: id });

/** "Tinubu Bola Ahmed" (INEC order, surname first) -> initials "BT". */
export function initials(name: string): string {
  const parts = name.split(/\s+/).filter(Boolean);
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return (parts[1][0] + parts[0][0]).toUpperCase();
}

/** "All Progressives Congress (APC)" -> "APC". */
export const partyShort = (party: string) => party.match(/\(([^)]+)\)\s*$/)?.[1] ?? party;

/** Status of a question for a candidate. Answers arrive in Phase 2; until handover all are grey. */
export type Status = 'not_sent' | 'waiting' | 'answered' | 'no_answer';
export function raceStatus(handoverAt: string): Status {
  return Date.now() < new Date(handoverAt).getTime() ? 'not_sent' : 'waiting';
}
export const STATUS_LABEL: Record<Status, string> = {
  not_sent: 'Not sent yet', waiting: 'Waiting for answer', answered: 'Answered', no_answer: 'No answer',
};
