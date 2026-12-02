# Nigeria Wants to Know

Independent public question platform for Nigeria's 2027 elections, run by the
GrassRoot News Project (GNP) with support from partner newsrooms. Nigerians suggest
questions for the candidates and add their names to the ones they want answered.

## Status

Phase 1, step 1 of 7: the database. Schema, security rules, functions, scheduled jobs,
sample data and tests are done. The website comes next.

## Database

`supabase/migrations/` holds the schema, one step per file:

| File | What it does |
| --- | --- |
| `extensions_and_schemas` | `private` schema, `pg_trgm`, `pgcrypto` |
| `core_tables` | states, races, candidates, questions, names (`backings`), state counts |
| `reference_data` | the 36 states and the FCT, the presidential race |
| `team_and_moderation_tables` | team, conflicts, devices, append-only log and notes, alerts, settings |
| `helper_functions` | role checks, conflict checks, network hashing, salts |
| `public_functions` | add or remove a name, suggest a question, similar questions |
| `moderation_functions` | approve, decline, merge, demote, freeze, notes, team management |
| `job_functions` | recounts, state counts, integrity scan, salt rotation |
| `rls_and_grants` | row-level security and privileges for every table and function |
| `cron_schedules` | Supabase Cron schedules (Supabase only) |

Key rules, all enforced inside the database:

- No personal data for citizens. A device is a random token stored as a hash. A network
  is the IP's /24 (IPv4) or /48 (IPv6) prefix, hashed with a salt that changes daily;
  old salts are deleted. Raw IPs are never stored.
- One name per device per question, three questions per device per race.
- The public can read published questions and safe columns only. Nobody, the team
  included, reads individual name records through the API.
- Every write goes through a function. Moderation needs an active team member signed in
  with two-step verification, checks declared conflicts and the devices the member has
  signed in from, and logs who, when, what and why. The log and integrity notes are
  append-only, even for the database owner.
- Counts are recounted every 10 seconds from the names table, so a popular question
  never queues writes on one row.

Limits and alert thresholds live in `private.settings` and can be tuned without a migration.

## Tests

Requires a local PostgreSQL 16+ server.

```bash
tests/db/run.sh          # fresh database, all migrations, all tests
tests/db/run.sh --seed   # the same, with the sample data loaded first
```

The runner stands in for Supabase's roles, default grants and auth functions
(`tests/db/supabase_stubs.sql`), so the security rules are tested under the same
conditions as on Supabase.

## Sample data

`supabase/seed.sql` loads about 40 sample questions in English and Pidgin, roughly 50,000
synthetic names and a fake burst of names on one question for the integrity view. It is
for development and previews only. Never load it into production.

## First admin

Team accounts are by invitation. To create the first admin:

1. Invite the person in Supabase Auth.
2. Once they have signed in and set up two-step verification, run as the database owner:

```sql
insert into public.team_members (user_id, display_name, role)
values ('<their auth user id>', '<their name>', 'admin');
```

After that, admins manage the team through the admin area.
