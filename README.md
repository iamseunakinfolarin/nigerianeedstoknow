# Nigeria Wants to Know

Independent public question platform for Nigeria's 2027 elections, run by the
GrassRoot News Project (GNP) with support from partner newsrooms. Nigerians suggest
questions for the candidates and add their names to the ones they want answered.

## Status

Phase 1, built and tested locally, not yet deployed:

1. Database: schema, security rules, functions, scheduled jobs, sample data, tests. Done.
2. Public pages: home, question, ask, search, rules, how counting works, about, partners,
   privacy (draft), your questions. Done.
3. Adding a name: device cookie, bot check, limits, live counts. Done.
4. Share cards (link-preview images). Done.
5. Moderation area with two-step sign-in.
6. Integrity view and alerts.
7. Load test.

## Website

Astro 7 on Cloudflare Workers, server-rendered with almost no JavaScript (a page is about
7 KB compressed). Public pages are cached at Cloudflare's edge for 30 seconds and live
counts for 15, so most views never reach the database. Each page loads its data with one
database function call (`board`, `question_page`, `live_counts`, `question_count`).

Adding a name (`/api/back`) and suggesting a question (`/api/ask`) check Cloudflare
Turnstile on the server, then call the database with the secret key. The device cookie is
set only there, so cached pages are the same for everyone.

## Local development

Needs Node 22+ and PostgreSQL 16+ running locally.

```bash
npm install
cp .dev.vars.example .dev.vars
NWTK_TEST_DB=nwtk_dev tests/db/run.sh --seed   # creates the dev database with sample data
npm run dev:api                                 # local stand-in for Supabase's API and jobs
npm run dev                                     # http://localhost:4321
```

`scripts/dev-api.mjs` stands in for Supabase locally: it runs each database function as
the role the key maps to (publishable key to `anon`, secret key to `service_role`), so
row-level security applies exactly as in production, and it runs the scheduled jobs.
Locally the bot check is skipped with `TURNSTILE_*=dev-bypass`, which the server refuses
unless the site runs on localhost.

To check the production build on a simulated low-cost Android phone (slow CPU, slow 3G):

```bash
npm run build && npx astro preview --port 4322
npm run test:e2e -- http://127.0.0.1:4322 ./screenshots
```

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

## Database tests

Requires a local PostgreSQL 16+ server.

```bash
tests/db/run.sh          # fresh database, all migrations, all tests
tests/db/run.sh --seed   # the same, with the sample data loaded first
```

The runner stands in for Supabase's roles, default grants and auth functions
(`tests/db/supabase_stubs.sql`), so the security rules are tested under the same
conditions as on Supabase.

## Preview site

A second Worker, `nigeria-wants-to-know-preview`, uses a separate Supabase project that
holds the sample data and Cloudflare's always-pass Turnstile test keys, so the real site
and its database stay clean. Deploy it with `scripts/deploy-preview.sh`. Add that
project's secret key as the Worker secret `SUPABASE_SECRET_KEY` so adding names works.

## Sample data

`supabase/seed.sql` loads about 40 sample questions in English and Pidgin, roughly 50,000
synthetic names and a fake burst of names on one question for the integrity view. It is
for development and previews only. Never load it into production.

`supabase/seed_candidates.sql` adds the 18 presidential candidates and running mates from
INEC's official final list (October 2026), written the way INEC prints them. Candidate
pages come in Phase 2; check the list against INEC again before launch.

## First admin

Team accounts are by invitation. To create the first admin:

1. Invite the person in Supabase Auth.
2. Once they have signed in and set up two-step verification, run as the database owner:

```sql
insert into public.team_members (user_id, display_name, role)
values ('<their auth user id>', '<their name>', 'admin');
```

After that, admins manage the team through the admin area.
