import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { config } from './config';

// Every public read is one database function call, so a page costs one round trip.
// The public client uses the publishable key: row-level security decides what it sees.
// The server client uses the secret key and is only for adding names and questions.

const options = {
  auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
};

let publicClient: SupabaseClient | undefined;
let serverClient: SupabaseClient | undefined;

function publicDb(): SupabaseClient {
  publicClient ??= createClient(config.supabaseUrl, config.supabasePublishableKey, options);
  return publicClient;
}

export function serverDb(): SupabaseClient {
  serverClient ??= createClient(config.supabaseUrl, config.supabaseSecretKey, options);
  return serverClient;
}

async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await publicDb().rpc(fn, args);
  if (error) {
    throw new Error(`${fn} failed: ${error.message}`);
  }
  return data as T;
}

export interface Race {
  id: number;
  type: 'presidential' | 'governorship';
  state_code: string | null;
  election_date: string;
  handover_at: string;
  status: 'draft' | 'open' | 'locked' | 'revealed' | 'closed';
}

export interface RankedQuestion {
  id: number;
  text: string;
  language: 'en' | 'pcm';
  status: 'published' | 'selected' | 'sent';
  backing_count: number;
  frozen: boolean;
  published_at: string;
}

export interface Board {
  race: Race;
  questions: RankedQuestion[];
  published_count: number;
  demoted: { id: number; text: string; demote_reason: string }[];
}

export interface QuestionPage {
  question: {
    id: number;
    race_id: number;
    text: string;
    language: 'en' | 'pcm';
    status: 'published' | 'selected' | 'sent' | 'merged';
    backing_count: number;
    count_updated_at: string | null;
    published_at: string | null;
    frozen: boolean;
    demoted: boolean;
    demote_reason: string | null;
    merged_into_id: number | null;
  };
  race: Race;
  rank: number | null;
  states: { code: string; name: string; count: number }[];
  notes: { body: string; created_at: string }[];
}

export interface SimilarQuestion {
  id: number;
  text: string;
  backing_count: number;
  score: number;
}

export const getBoard = (raceId?: number, limit = 50) =>
  rpc<Board | null>('board', { p_race_id: raceId ?? null, p_limit: limit });

export const getQuestionPage = (id: number) => rpc<QuestionPage | null>('question_page', { p_id: id });

export const getLiveCounts = (raceId: number) =>
  rpc<{ counts: Record<string, number>; frozen: number[]; updated_at: string | null }>('live_counts', {
    p_race_id: raceId,
  });

export const getQuestionCount = (id: number) =>
  rpc<{ id: number; count: number; status: string; frozen: boolean; updated_at: string | null } | null>(
    'question_count',
    { p_id: id },
  );

export const findSimilar = (raceId: number, query: string, limit = 5) =>
  rpc<SimilarQuestion[]>('similar_questions', { p_race_id: raceId, p_query: query, p_limit: limit });
