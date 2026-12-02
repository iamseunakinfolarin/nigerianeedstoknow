-- Team, moderation log, integrity notes and alerts, and private settings.

create table public.team_members (
  user_id uuid primary key references auth.users (id),
  display_name text not null check (char_length(btrim(display_name)) > 0),
  role text not null check (role in ('moderator', 'editor', 'admin')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

-- Links a team member has declared to a candidate or party. They can't act in that race.
create table public.team_conflicts (
  user_id uuid not null references public.team_members (user_id),
  race_id bigint not null references public.races (id),
  description text not null check (char_length(btrim(description)) > 0),
  declared_at timestamptz not null default now(),
  primary key (user_id, race_id)
);
create index team_conflicts_race_id_idx on public.team_conflicts (race_id);

-- Devices each team member has signed in from, for the "suggested or backed" rule.
create table public.team_devices (
  user_id uuid not null references public.team_members (user_id),
  device_hash bytea not null check (octet_length(device_hash) = 32),
  first_seen_at timestamptz not null default now(),
  primary key (user_id, device_hash)
);
create index team_devices_device_hash_idx on public.team_devices (device_hash);

-- Every moderation action: who, when, what, why. Append-only (see triggers below).
create table public.moderation_actions (
  id bigint generated always as identity primary key,
  question_id bigint references public.questions (id),   -- null for team actions
  actor_id uuid not null references public.team_members (user_id),
  action text not null check (action in (
    'approve', 'approve_with_edit', 'decline', 'merge',
    'demote', 'undemote', 'freeze', 'unfreeze', 'add_note', 'acknowledge_alert',
    'set_member', 'declare_conflict', 'remove_conflict')),
  reason text not null check (char_length(btrim(reason)) > 0),
  details jsonb not null default '{}',
  created_at timestamptz not null default now()
);
create index moderation_actions_question_id_idx on public.moderation_actions (question_id);
create index moderation_actions_actor_id_idx on public.moderation_actions (actor_id);
create index moderation_actions_created_at_idx on public.moderation_actions (created_at desc);

-- Public notes on a question's integrity. Append-only: corrections are new notes.
create table public.integrity_notes (
  id bigint generated always as identity primary key,
  question_id bigint not null references public.questions (id),
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  created_by uuid not null references public.team_members (user_id),
  created_at timestamptz not null default now()
);
create index integrity_notes_question_id_idx on public.integrity_notes (question_id);
create index integrity_notes_created_by_idx on public.integrity_notes (created_by);

-- Raised by the integrity scan job; acknowledged by the team.
create table public.integrity_alerts (
  id bigint generated always as identity primary key,
  question_id bigint not null references public.questions (id),
  kind text not null check (kind in ('spike', 'network_burst')),
  details jsonb not null default '{}',
  created_at timestamptz not null default now(),
  acknowledged_by uuid references public.team_members (user_id),
  acknowledged_at timestamptz,
  acknowledge_note text,
  constraint integrity_alerts_ack_complete
    check ((acknowledged_at is null) = (acknowledged_by is null))
);
create index integrity_alerts_question_id_idx on public.integrity_alerts (question_id, kind, created_at desc);
create index integrity_alerts_acknowledged_by_idx on public.integrity_alerts (acknowledged_by);
create index integrity_alerts_open_idx on public.integrity_alerts (created_at desc)
  where acknowledged_at is null;

-- Append-only enforcement, including for admins and the table owner.
create or replace function private.forbid_change() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception '% is append-only', tg_table_name using errcode = '42501';
end $$;

create trigger moderation_actions_append_only
  before update or delete on public.moderation_actions
  for each row execute function private.forbid_change();
create trigger moderation_actions_no_truncate
  before truncate on public.moderation_actions
  for each statement execute function private.forbid_change();

create trigger integrity_notes_append_only
  before update or delete on public.integrity_notes
  for each row execute function private.forbid_change();
create trigger integrity_notes_no_truncate
  before truncate on public.integrity_notes
  for each statement execute function private.forbid_change();

-- Private: one random salt per day (Lagos time) for network hashes. Old salts are
-- deleted, so the same network can't be traced from one day to the next.
create table private.network_salts (
  day date primary key,
  salt bytea not null check (octet_length(salt) = 32),
  created_at timestamptz not null default now()
);

-- Private: watermarks for scheduled jobs.
create table private.job_state (
  name text primary key,
  last_run_at timestamptz not null
);

-- Private: limits and thresholds, tunable without a migration.
create table private.settings (
  key text primary key,
  value numeric not null,
  description text not null
);

insert into private.settings (key, value, description) values
  ('names_per_race', 3, 'Questions one device can back in a race'),
  ('device_submissions_per_day', 5, 'Questions one device can suggest per 24 hours'),
  ('network_submissions_per_hour', 60, 'Questions one network can suggest per hour'),
  ('network_names_per_minute_block', 600, 'Names per minute from one network before new ones are refused'),
  ('spike_min_names', 200, 'Minimum names in 10 minutes before a spike alert'),
  ('spike_multiplier', 5, 'Spike alert when the last 10 minutes exceed the hourly pace by this factor'),
  ('burst_min_names', 100, 'Minimum names in 15 minutes before a network burst alert'),
  ('burst_share', 0.3, 'Network burst alert when one network has this share of recent names'),
  ('alert_cooldown_minutes', 30, 'Minimum gap between alerts of the same kind on a question'),
  ('duplicate_similarity', 0.45, 'Similarity at which a new question is flagged as a possible duplicate'),
  ('typo_fix_similarity', 0.5, 'Minimum similarity between submitted and edited text for a typo fix')
on conflict (key) do nothing;

-- Private: words that flag a question for a closer look. A person always decides.
-- The team should extend this list, including slurs in Nigerian languages.
create table private.flag_terms (
  term text primary key check (term = lower(term)),
  kind text not null check (kind in ('allegation', 'threat', 'hate_speech'))
);

insert into private.flag_terms (term, kind) values
  ('thief', 'allegation'), ('thieves', 'allegation'), ('stole', 'allegation'),
  ('looter', 'allegation'), ('looters', 'allegation'), ('corrupt', 'allegation'),
  ('fraudster', 'allegation'), ('criminal', 'allegation'), ('liar', 'allegation'),
  ('ole', 'allegation'),
  ('kill', 'threat'), ('killed', 'threat'), ('burn', 'threat'), ('bomb', 'threat'),
  ('shoot', 'threat'), ('die', 'threat'), ('we go deal with', 'threat')
on conflict (term) do nothing;

alter table private.network_salts enable row level security;
alter table private.job_state enable row level security;
alter table private.settings enable row level security;
alter table private.flag_terms enable row level security;
