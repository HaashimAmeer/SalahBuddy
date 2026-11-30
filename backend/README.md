# SalahBuddy backend (Supabase)

The server side of **SPEC-V4** — real circles instead of `BuddySimulator`.

One rule governs everything here: **the server stores facts, never scores.**
A post is "user X prayed Y on day Z at tier T". Every client re-derives the
leaderboard from those facts with `GameEngine`, exactly as it does today for
simulated buddies. That keeps `GameEngine` the single source of scoring truth
(CLAUDE.md), keeps the backend dumb enough to be fully testable, and means a
scoring change ships in an app update with no migration.

The iOS app still runs the simulator by default. This backend is Phase A of the
rollout in SPEC-V4 §10: schema, RLS, functions, CI. Nothing in the app depends
on it being up.

---

## What lives where

```
backend/
  supabase/
    config.toml                     # CLI project config. No refs, URLs or keys — ever.
    seed.sql                        # STAGING-ONLY demo circle, idempotent, hand-written uuids
    migrations/
      20260821000100_init.sql       # enums, tables, constraints, indexes, the cap/limit constants
      20260821000200_rls.sql        # enable RLS + every policy + COLUMN-SCOPED grants (never `anon`)
      20260821000300_triggers.sql   # updated_at, cap-8, profile auto-create, photo tombstones,
                                    #   departures, the device cap, frozen created_at
      20260821000400_rpcs.sql       # create/join/leave/rename circle, nudges, retention, delete_account
      20260821000500_storage.sql    # private `prayer-photos` bucket + path-scoped object policies
      20260821000600_realtime.sql   # what is published (and what deliberately is not)
      20260821000700_reports.sql    # UGC reports — insert-only for the reporter, read by nobody else
      20260821000800_reports_subject.sql  # a report keeps its own copy of WHO and WHERE (undo-proof)
      20260821000900_register_device.sql  # claim an APNs token that changed hands on one phone
      20260822000100_circle_cap_12.sql    # the circle cap moves from 8 to 12
      20260822000200_post_utc_offset.sql  # record the poster's zone on every post
      20260822000300_post_identity_offset.sql # ...and put it in the posts unique key
      20260822000400_post_zone_wildcard.sql   # a NULL offset is a wildcard, not a third zone
      20260822000500_device_utc_offset.sql    # the RECIPIENT's zone, so push can skip a stale day
      20260828000100_reports_triage.sql   # a report can be CLOSED — handled_at + what was done
      20260828000200_live_activity_tokens.sql # v5 §6 — ActivityKit's ephemeral push tokens,
                                    #   their own table (devices is keyed on a STABLE token)
    functions/
      _shared/                      # apns.ts, auth.ts, db.ts, http.ts, liveactivity.ts,
                                    #   messages.ts, sweep.ts, util.ts, validate.ts, zones.ts
      notify/index.ts               # Deno.serve, and nothing else
      notify/handlers.ts            # post / join / nudge push fan-out (APNs, signed in-function)
      retention/index.ts            # Deno.serve + auth, and nothing else
      retention/handlers.ts         # the ~30-day photo sweep, then v5 §6's token backstop
      sweep-orphans/index.ts        # deletes the auth.users shells delete_account() cannot
  scripts/
    triage_reports.sh               # READ and act on `reports` — the guideline 1.2 desk
                                    #   (service_role key from the environment; never printed)
  tests/
    shim/00_supabase_shim.sql       # fakes auth.*/storage.*/the API roles on vanilla Postgres
    sql/01..30_*.sql                # assertion tests — RLS, caps, privacy, constraints
    run_sql_tests.sh                # scratch DB -> shim -> migrations -> assertions
    deno/*_test.ts                  # unit tests for the function helpers (offline, no permissions)
    deno/fake_supabase.ts           # PostgREST-shaped fake client, so db.ts runs against real rows
                                    #   (it PROJECTS `.select()` — a column db.ts stops asking for
                                    #    comes back missing, the way it would from Postgres)
```

Migrations are named `<timestamp>_name.sql` because `supabase db push` applies
them in lexical order — the same order `run_sql_tests.sh` uses, so local runs
and the real project can never diverge on ordering.

### The pieces worth knowing before you edit anything

- **`public.current_circle_id()`** is the read predicate for almost every
  policy. It is `SECURITY DEFINER` on purpose: a plain function would re-enter
  `circle_members`' own SELECT policy and recurse.
- **Enum labels match the Swift `rawValue`s exactly** — `log_tier` is
  `'onTime','prayed','lastCall','closeCall','qada'`, camelCase and quoted. If
  you rename a case in `Models.swift`, this is a migration, not a refactor.
- **`day_key` is the client's schedule day**, `yyyy-MM-dd`, and the
  Isha-after-midnight rule travels with the post. The server never re-derives
  it (it does not know the member's timezone or prayer windows, and should not).
- **`logged_at` is UTC; `day_key`/`week_key` are client-local strings.** v4
  assumes same-city circles; cross-timezone circles render each member by their
  own `day_key` and that is an accepted soft spot (SPEC-V4 §7).
- **Automatic RLS is OFF on this project**, so every table needs an explicit
  `enable row level security`. Test 12 walks `pg_class` and fails the build if
  one is missed — that assertion exists because the failure mode is silent.
- **Grants are column-scoped wherever a table has a column the client must not
  write.** A policy answers "which rows"; only the grant answers "which
  columns". `posts.created_at` is the retention clock, so a table-wide UPDATE
  lets a client re-date a row to 2126 and its photo never expires;
  `circles.code` is the invite, so a table-wide UPDATE lets any member kill
  every outstanding invite (or set the code to `''` and capture anyone whose
  join field was blank). Test 12 pins the column matrix in both directions.
- **The keys carry `circle_id`.** `posts` is unique on
  `(user_id, circle_id, day_key, prayer, utc_offset)`, and `excused_days` /
  `recovery_weeks` key on `(user_id, circle_id, …)`. Your rows outlive your
  membership (§2), so a key without the circle makes the join-backfill of your
  current week collide with the rows still sitting in the circle you just left.
- **...and `posts` carries `utc_offset`, NULLS NOT DISTINCT** (migration
  `20260822000300`). A long-haul flight makes two genuinely different prayers
  share one `day_key`, so the zone is part of the row's identity; `nulls not
  distinct` keeps pre-`20260822000200` rows, which have no offset, deduping
  against each other. On real offsets this rule is deliberately LOOSER than the
  client's, which folds offsets within 3h together so a DST hour never splits a
  prayer — do not "tighten" it to match. Test 27 pins both halves.
- **A NULL `utc_offset` is a WILDCARD, and that needs a trigger** (migration
  `20260822000400`, `posts_zone_wildcard`). `nulls not distinct` makes NULL
  equal to NULL and to nothing else, which leaves one pair the index cannot
  see: a zoneless legacy row beside a zoned one. That is one prayer written
  twice — the v4 rollout produces it by itself, from one device on an old build
  and one on the new — and it scores that prayer twice on every circle-mate's
  leaderboard, permanently, because no later upsert ever conflicts with either
  row. The trigger refuses the pair with **23505**, so the client's existing
  slot-repair path (`SupabaseCircleTransport.upsertPost` →
  `updatePostSlot`, scoped `utc_offset = n OR utc_offset is null`) lands on the
  row that refused the insert. It stays SILENT on the pairs the unique key
  already refuses: `on conflict do nothing` can swallow a constraint violation
  and cannot swallow a trigger's exception, and `seed.sql` runs twice. Test 28.
- **Two tables are the sweep's private bookkeeping** and are granted to nobody:
  `circle_departures` (who left which circle, and when — the purge clock) and
  `photo_tombstones` (Storage paths whose row is gone). The tombstone list is
  precisely the set of paths the storage policy is hiding, so `authenticated`
  reaching it would undo the point; the policy consults
  `photo_is_pending_deletion()` instead.

---

## Running the tests locally

**There is no Docker in the cloud sandbox, so `supabase start` is not an
option**, and `*.supabase.co` is blocked by egress policy. Everything below
runs against a plain Postgres 16 with the shim applied. That is not a
downgrade: the shim gives the migrations a real `auth.users`, real
`auth.uid()`/`auth.jwt()` claim helpers, real `anon`/`authenticated`/
`service_role` roles and a minimal `storage` schema, so the policies under test
are the ones that ship.

The shim also reproduces the one piece of Supabase that is a *trap* rather than
a convenience: the default privileges on `public` that grant every newly created
table and function to `anon`, `authenticated` and `service_role`. A vanilla
Postgres has no such thing, so without them the sandbox would be **more locked
down than production** and test 12's "anon holds nothing" assertion would pass
while describing a database it had never seen. With them in place the migrations
have to revoke for real — which is why `20260821000200_rls.sql` resets both
roles before granting back, verb by verb.

### SQL suite

```bash
# The sandbox's Postgres (socket mode, trust auth, superuser postgres):
backend/tests/run_sql_tests.sh

# Any other cluster — full conninfo:
PGURI=postgresql://postgres@localhost:5432/postgres PGPASSWORD=postgres \
  backend/tests/run_sql_tests.sh

# ...or the usual libpq variables (defaults shown: -h /tmp -p 5433 -U postgres):
PGHOST=/tmp PGPORT=5433 PGUSER=postgres backend/tests/run_sql_tests.sh
```

It creates a throwaway database (`salahbuddy_test_$$`, dropped on exit), applies
the shim, then every migration, then every `tests/sql/*.sql`, and finally
`seed.sql` **twice** — the seed is staging-only and `supabase db push` never
runs it, so nothing else would notice it rotting against a schema change, and
applying it twice is what proves the idempotence it claims. Printing `PASS`/
`FAIL` per file, exiting non-zero if any failed. Passwords stay in `PGPASSWORD`
rather than the URI so nothing secret can end up in an echoed conninfo string.
Set `SCRATCH_DB` to keep a fixed name if you want to poke at the database
afterwards (it is still dropped at exit — comment out the trap).

Tests impersonate users with `set local role authenticated` +
`set local request.jwt.claims`, each file in its own transaction, so they leave
no residue and can run in any order. Each is handed `:migrations_dir` as a psql
variable, so a test can `\i` a real migration file (test 17 re-runs the realtime
one against a half-published publication) instead of pasting a copy of its SQL —
a test that reimplements the migration proves nothing about the migration.

### Edge functions

```bash
cd backend
deno check supabase/functions/_shared/*.ts supabase/functions/*/index.ts tests/deno/*.ts
deno test tests/deno/
```

No permission flags: the helpers are pure and every test injects its own
`fetch`, so APNs signing and payload building are covered with zero network. If
a test suddenly needs `--allow-net`, it stopped being a unit test. `notify_test.ts`
reaches further — it runs the real `_shared/db.ts` helpers against
`fake_supabase.ts` — and still needs nothing: the handlers take their client as a
parameter, and APNs being unconfigured (no key, and no `--allow-env` to read one)
is exactly the log-and-skip path the fan-out counts are read from.

One local gotcha, and it is not the repo's fault: `deno test` now loads
`npm:@supabase/supabase-js` (via `db.ts`), and Deno searches PARENT directories
for a `package.json`. If it finds one — `~/package.json` is enough — it switches
to node_modules resolution for this repo too and both commands fail with
*"Could not find a matching package … in the node_modules directory"*. The fix
is `deno install --entrypoint supabase/functions/notify/index.ts`, which
installs into that ancestor's `node_modules`, or removing the stray file. CI
checks out into a clean tree and never sees it.

Only `npm:` and `node:` specifiers work in this sandbox — `jsr:`, `deno.land`
and `esm.sh` are blocked. `@supabase/supabase-js` is therefore imported as
`npm:@supabase/supabase-js@2.58.0`, which the Supabase edge runtime supports.

---

## How CI deploys

`.github/workflows/backend.yml`, path-filtered to `backend/**` — minus
`backend/README.md` and `backend/scripts/**`, neither of which deploys
anything. Without those two exclusions a typo fix in these docs, or a one-line
change to the triage CLI an operator runs from their own terminal, would run
`link` → `db push` → `functions deploy` against the live project and mint three
throwaway auth users that nothing deletes. `backend/tests/**` is deliberately
still in: a change to the suite is exactly what `test` exists to run. Three jobs:

| job | runs when | does |
|---|---|---|
| `test` | every push to `staging`, `production`, `dev/**` | `bash -n` + shellcheck over `scripts/` and `tests/`, Postgres 16 service → `run_sql_tests.sh`, then `deno check` + `deno test` |
| `deploy-staging` | `test` passed **and** ref is `staging` | `supabase link` → `db push` → `functions deploy --use-api` |
| `smoke-staging` | `deploy-staging` actually deployed | curl-level proofs against staging with the publishable key only |

Pushes to `dev/**` stop after `test` — iterate freely, merge to `staging` when
you want the real project updated. Pushes to `production` also stop after
`test` (see the TODO below). `concurrency` deliberately does **not** cancel in
progress: killing a run mid `db push` can leave the remote migration history
half-applied.

A second workflow, **`.github/workflows/maintenance.yml`**, is not part of that
pipeline: it is the *scheduler* (see "Scheduled maintenance" below) and runs on
a nightly cron rather than on a push.

### Credentials CI expects

Nothing here is stored in the repo. Names only:

| name | kind | used by |
|---|---|---|
| `SUPABASE_ACCESS_TOKEN` | secret | `deploy-staging` (Supabase account token) |
| `SUPABASE_STAGING_PROJECT_REF` | secret | `deploy-staging` |
| `SUPABASE_STAGING_DB_PASSWORD` | secret | `deploy-staging` |
| `SUPABASE_STAGING_SERVICE_ROLE_KEY` | secret | `maintenance` — see "Scheduled maintenance" |
| `SUPABASE_STAGING_USER_SWEEP_APPLY` | variable, optional | `maintenance`; `true` lets the account sweep delete rather than report |
The smoke proofs need no configuration: they read the staging URL and publishable key from
`Sources/Core/Sync/SupabaseConfig.swift`, so they exercise the exact values the app ships. Set the
repo variables `SUPABASE_STAGING_URL` / `SUPABASE_STAGING_PUBLISHABLE_KEY` only to point them at a
different project (a fork, a throwaway).
| `SUPABASE_STAGING_PUBLISHABLE_KEY` | **variable** (secret also accepted) | `smoke-staging` |
| `SUPABASE_STAGING_AUTH_OPTIONAL` | variable, optional | set to `true` only if staging deliberately has email signups off |

The URL and publishable key are *variables* rather than secrets on purpose:
neither is confidential (both ship inside the iOS binary), and variables stay
readable in the Actions UI, which is what makes a smoke failure debuggable. The
workflow masks them anyway before the first request, because this repo is
public and a project ref in a log is still noise nobody needs.

Every job **skips with an explanatory notice** when its credentials are absent —
a fork or a fresh clone gets a green, self-explaining run instead of red Xs.

### What the smoke test proves

It is the Phase A exit criterion ("staging accepts a signed-in user via a
curl-level test", SPEC-V4 §10), re-run on every deploy. **First scored 53
passed, 0 failed on `9669ad0` (2026-08-21)** — the criterion is met.

1. The publishable key **on its own reads nothing** — every table carrying a
   grant to `authenticated` (`posts`, `profiles`, `circles`, `circle_members`,
   `excused_days`, `recovery_weeks`, `custom_challenges`, `devices`, `nudges`,
   `reports`) denied or empty, both with `apikey` alone and with an anon
   bearer. RLS, not key custody, is the security boundary; this is the
   assertion that says so out loud. A `404` is scored as a FAILURE, not a
   denial: PostgREST answers `404/PGRST205` for a table missing from the schema
   cache, so treating it as "denied" reports a broken deploy as a row of green
   ticks.

   `PROBE_TABLES` is the list, and it is deliberately the same set SQL test
   12's RLS sweep walks — the earlier hand-picked five left `devices` (APNs
   tokens), `nudges` (who nudged whom) and `reports` (who reported whom)
   unprobed, which are the three whose contents would be worst to leak.
2. Three throwaway users sign up and sign in for real tokens. The address
   domain is `SUPABASE_STAGING_CI_EMAIL_DOMAIN`, defaulting to
   `salahbuddy.app`: Supabase's validator refuses `@example.com` outright.
3. User A's `create_circle` returns a circle and a 6-char invite code from the
   unambiguous alphabet (the code's *value* is masked — a public log should not
   hand out live invites).
4. User B joins with that code and sees a 2-person roster.
5. User C creates an unrelated circle, posts into it and marks a resting day;
   **user B cannot see that post**, sees an empty feed, and sees exactly one
   circle — their own.
6. The proof-1 reads are repeated **while those rows exist**. Proof 1 runs
   before anything has been created and the cleanup trap deletes it all again,
   so on its own it reads empty tables — which passes identically with RLS
   switched off. Proof 6 is the assertion; proof 1 is the smoke check.

Every assertion prints `PASS`/`FAIL`/`SKIP` and lands in the job summary.
Tokens, passwords and invite codes are masked; the run ends by calling
`delete_account()` for each throwaway user. If the project cannot mint a user
(email provider off, or "Confirm email" on — a CI user can never click a link),
the job says exactly which dashboard toggle to flip and **fails**, rather than
reporting proof 1's passes as success. A green tick that proved nothing is the
one outcome this job must never produce.

#### Where "Confirm email" actually lives (2026-08-21)

Enabled on staging so the proofs can run: the **Email** provider is on (it is
by default) and **Confirm email** is **off**. Staging holds no real data. The
proofs have now passed (53/53), but leave it off: they re-run on every deploy
and turning it back on breaks them again.

**The setting is not where you would look for it.** "Confirm email" is NOT
inside the Email provider's dialog — it is a project-level setting in the
**User Signups** block at the top of *Authentication → Sign In / Providers*,
and it has its **own separate "Save changes" button**. Toggling it inside the
provider dialog and saving there does nothing, which looks exactly like the
setting not taking effect.

Recorded because the failure it causes is indistinguishable from the provider
being off, and the next person to hit it will otherwise spend the same twenty
minutes in the wrong dialog.

The **Google** provider's *Client IDs* field already contains the iOS client
id (`923951498597-…apps.googleusercontent.com`), so nothing is needed there.
CI cannot check that one — a wrong value there surfaces only when somebody
taps "Sign in with Google" on a real phone.

### Manual deploy, when you need it

```bash
cd backend
export SUPABASE_ACCESS_TOKEN=...          # never write these into a file in this repo
export SUPABASE_DB_PASSWORD=...
supabase link --project-ref <ref>
supabase db push --linked
supabase functions deploy --use-api
```

Function runtime secrets (`APNS_KEY`, `APNS_KEY_ID`, `APNS_TEAM_ID`,
`APNS_BUNDLE_ID`) are set out of band with `supabase secrets set` — they are
not in CI, and `apnsConfigured()` makes every send path log-and-skip when they
are missing, so an unconfigured project still works, just silently.
`SUPABASE_URL`/`SUPABASE_SERVICE_ROLE_KEY` are injected by the platform; never
add them to the repo.

`supabase link` writes `backend/supabase/.temp/`, which contains the linked
project ref. **Do not commit it** (see the TODO below).

Free-tier note: Supabase pauses idle projects after ~a week. If a deploy fails
with a connection error after a quiet stretch, unpause the project in the
dashboard first.

---

## Cap 12 means twelve people, total

A v4 circle holds **12 members in total, including you** — not 12 friends plus
you. The simulator's `maxFriends = 11` counts *friends* excluding you, so both
modes seat twelve.

It was 8 through the beta, and the demo/real pair showed 9 faces against 8. That
was not a decision anybody made: the 8 came from a v2/v3 comment about the
SIMULATED circle ("sharing five photos a day is an intimate thing; past ~8 it
stops feeling like a circle"), real circles inherited the number without
re-deriving it, and the two modes then counted it differently. 12 was picked on
purpose — it seats a family or a masjid friend group, and it stays inside what
the sync path was built for. The reconciling pull reads the whole 35-day window
for every member and every device re-runs `GameEngine` over all of it, so the
payload is ~1,400 posts at 8 seats and ~2,100 at 12. That is why it is 12 and
not 50.

The number lives in exactly one place, `public.circle_max_members()` (immutable,
returns 12), so SQL, tests and any future client check agree by construction.
`CircleSeamTests` asserts the client's two constants match it and each other.

Enforcement is two mechanisms, not one:

- **One circle per user** is `unique (user_id)` on `circle_members`. Not a
  trigger — a constraint, so it holds under any concurrency.
- **The ≤12 cap** is a `BEFORE INSERT` trigger that first takes
  `pg_advisory_xact_lock(hashtext(circle_id))` and then counts. Without the
  lock, two simultaneous joins both see 11 and both succeed; with it, the
  thirteenth member gets `SQLSTATE SB409`. Test 01 asserts the 12th succeeds and
  the 13th does not, deriving both from `circle_max_members()` so it follows the
  cap instead of failing for the wrong reason when it next moves.

`join_circle` surfaces failures as SQLSTATEs the client can branch on:
`SB404` unknown code · `SB409` circle full · `SB410` already in a circle ·
`SB401` not signed in.

---

## Privacy invariants

These are product promises expressed as schema. Treat them as tests, not
preferences.

- **`excused_days` has no `reason` column, and never will.** The circle sees a
  gentle "resting" flag; *why* someone is excused never leaves their device
  (SPEC-V4 §3). Test 08 fails the build if a `reason`/`note`/`comment`/`detail`
  column ever appears there, and pins the whole column list besides — a guard
  against the well-meaning migration that "just adds a note field".
- **Recovery XP is an opaque weekly total.** `recovery_weeks` stores
  `(user_id, circle_id, week_key, xp)` and nothing about *what* was done. Dhikr counts and
  good-deed choices stay local. The scoreboard stays fair for anyone on a break
  without narrating their life to the group.
- **The timestamps on those two rows are not readable by the circle either.**
  SELECT on `excused_days` and `recovery_weeks` is column-scoped, because a bare
  flag stops being bare when a circle-mate can see `created_at` — the minute
  somebody's break started — and an opaque total stops being opaque when
  `updated_at` advances on every dhikr tap and every good deed. The client
  already declines to mirror both (`RemoteModels.swift` says so in as many
  words), but "the honest client does not ask" is not a boundary; the grant is.
  Test 19 reads them as a circle-mate and expects `insufficient_privilege`,
  including through a lazy `select *`.
- **Nothing is world-readable.** `anon` is explicitly *revoked* from every table
  and RPC — not merely left ungranted, because Supabase's default privileges on
  `public` hand new objects to `anon` before a migration says a word. Every read
  predicate is "the row's circle is *my* circle", every write predicate adds
  "and the row is mine". `service_role` bypasses RLS and therefore never touches
  a client; only the edge functions hold it, injected by the platform.
  `authenticated` is reset the same way and granted back verb by verb, so the
  privilege matrix in `20260821000200_rls.sql` is the one that deploys — test 12
  pins it in both directions (an extra verb fails; a missing one fails too).
- **Photos are private objects in a private bucket**, keyed
  `<circle_id>/<user_id>/<uuid>.jpg`. Folder 1 is the read scope, folder 2 is
  the owner — which is what makes the storage policies one-liners. 5 MiB cap,
  `image/jpeg` only.
- **Nudges are rate-limited by their primary key** —
  `(sender_id, recipient_id, day_key, prayer)` — *plus* two clock-based bounds,
  because the key alone is only a limit against an honest client. `day_key` is
  the caller's schedule day, so an unbounded one is ~18 million fresh primary
  keys against one circle-mate (3.65M days × 5 prayers), each a real push.
  `record_nudge()` therefore rejects a `day_key` more than a day either side of
  `now()` (±1 day covers every real timezone offset) and caps a sender at
  `nudge_hourly_cap()` per hour. A second nudge in the same window is not an
  error, it returns `false` — the caller gets
  `{sent:false, reason:"rate_limited"}` and nobody's phone buzzes twice.
- **A phone's `devices` row follows its APNs token, and only `register_device()`
  can move it.** `apns_token` is the primary key and one install keeps the same
  token for life, so when a second person signs in on that phone the row has to
  change hands. A client `upsert(on_conflict=apns_token)` cannot do it:
  ON CONFLICT DO UPDATE tests the UPDATE policy's USING clause against the
  EXISTING row, and `devices_all` is `user_id = auth.uid()`, so the previous
  account's row is a `42501` the new account can neither update nor delete. It
  would simply stay — the old circle pushing a friend's name and prayer to a
  phone somebody else is now holding. The RPC is SECURITY DEFINER and deletes
  any row carrying that token before inserting the caller's; deleting by token
  alone is safe because a token is an unguessable value APNs issues to one
  install. Test 26 pins both halves.
- **A post's push is scoped to the day it is about, and "unknown" is never
  silence** (migration `20260822000500`, `functions/_shared/zones.ts`, test 29
  + `tests/deno/zones_test.ts`). `notify` used to fan "📸 X posted first for
  Fajr" out to every member regardless of where they were standing: a 5am Fajr
  in Mumbai woke a friend in Seattle at 4:30pm, twelve hours after their own
  Fajr. `devices.utc_offset` is the missing half of `posts.utc_offset` — with
  both, the function can compute each recipient's local day and drop the ones
  the post has already gone stale for. Four things about it are load-bearing:
  - **the window is anchored on the POSTER**, spanning `day_key` to the
    poster's own current local day. That is what guarantees nobody in the
    poster's own zone is ever filtered, and it is what keeps an Isha logged
    after midnight — which carries YESTERDAY's `day_key` — reaching the same
    city. A bare `recipient_day == day_key` would have silenced that case for
    everyone, in one line, with no timezone involved at all.
  - **the recipient gets the same after-midnight allowance**, or the poster's
    half of it is a bug rather than a fix. `day_key` is a SCHEDULE day and
    `localDayKey` is a CALENDAR day, and between midnight and dawn those are
    two different dates: with the poster in London at 23:30 the window is a
    single date, so a circle-mate one hour east reading 00:30 — the same clock
    face that keeps a same-city recipient in — was dropped for standing on
    tomorrow's date. Seattle/Denver and UK/Central Europe lost the "posted
    first for Isha" push that way most nights. `isCurrentForOffset` therefore
    accepts `window.to + 1` while the recipient is before dawn
    (`PRE_DAWN_SECONDS`, a flat four hours — the function has no coordinates
    and so cannot know their real Fajr). It only ever ADDS recipients, so the
    poster-zone invariant is untouched.
  - **NULL is a third answer, not a zone.** The column is nullable forever and
    has no default: every row written before the migration genuinely has no
    offset, and 0 is a real place (London in winter, Reykjavík all year), so a
    `not null default 0` would file every unknown device in Greenwich and mute
    the ones whose day has not turned over. A NULL recipient offset is always
    notified; a post with a NULL `utc_offset` filters nobody at all.
  - **only the post fan-out is filtered.** A nudge is aimed at one named person
    a human just picked out of a grid and never goes through `fanOut`;
    `{kind:"join"}` is not about a day and passes no window. Nothing enforces
    that but the absence of an argument at two call sites, so
    `tests/deno/notify_test.ts` pins it: the same three phones — Seattle,
    Mumbai at 17:30 on the same date, and an iPad that has never said where it
    is — go through all three handlers, and only the post drops anybody. It is
    why the work lives in `notify/handlers.ts` and `notify/index.ts` is a bare
    `Deno.serve`: a module with a top-level serve cannot be imported by a test
    that runs with no permissions.

    The friend-activity toggle below is the SECOND rule set only by a call-site
    argument, in the same object literal, and it is pinned in the same file by a
    fourth phone (Salma, standing beside the poster with the toggle off): the
    post skips her, the join reaches her. Both rules can also die one layer
    down, by `db.ts` quietly dropping a column from a `.select()` list, which is
    why `fake_supabase.ts` projects — select `user_id,apns_token,environment`
    without `utc_offset` and every recipient reads as unknown-offset, so nobody
    anywhere is ever filtered, and a fake that handed back whole rows would stay
    green through it.
  `register_device()` gained `p_utc_offset int default null` here, and the
  three-argument function was DROPPED rather than left beside it — two
  overloads differing only by a defaulted trailing parameter make every
  existing call ambiguous. An out-of-range offset is coerced to NULL by the RPC
  rather than raised, because a phone with no `devices` row gets no nudges and
  no join alerts either: a bad clock must cost the filtering, never the
  registration.
- **Push is opt-in and first-only.** §6's friend-activity alert is
  `devices.notify_friend_activity`, which mirrors `AppSettings` and defaults to
  **false**; the POST fan-out filters on it (a join and a nudge do not — neither
  is friend activity — and `tests/deno/notify_test.ts` pins all three), because
  iOS cannot suppress an alert it has already been handed. `notify` announces a
  post only when no earlier post exists for that `(circle, day, prayer)` and
  claims `posts.notified_at` as a one-shot lease, so a circle of 12 produces one
  alert per window rather than 11 — and the same `postId` can never be
  re-announced. `{kind:"join"}` claims
  `circle_members.announced_at` the same way.
- **v5 §5: EVERY post sends a QUIET reload push, the first one included.** The
  collapsed alert above is right for the tray and wrong for a home-screen
  widget, which would otherwise sit on "3 of 5" for the rest of the window. So
  every post fans out a payload with **no alert in it at all** —
  `content-available: 1`, `apns-push-type: background`, `apns-priority: 5`,
  collapsed per *window* rather than per poster, 30-minute TTL. Nothing reaches
  Notification Centre; the app wakes, pulls, rewrites `widget.json` and reloads
  its timelines. Four properties, all pinned in `tests/deno/notify_test.ts`: it
  obeys the SAME zone-relevance filter the alert does; it is deliberately
  **not** gated on `notify_friend_activity` (that toggle is about being
  *buzzed*, it is off by default, and gating a push that shows nothing would
  leave almost every widget stale); both APNs headers move with the payload
  shape (a `content-available` payload at priority 10 is rejected 400
  /BadPriority, which `sendAPNs` records as an ordinary delivery failure while
  the reply still says 200 — total, silent, and indistinguishable from
  throttling); and it spends the same `posts.notified_at` lease — which is why
  the lease is claimed *before* the first-post check, so an unleased silent
  fan-out cannot be triggered in a loop. Apple throttles background pushes and
  guarantees nothing: this is a bonus, and the next foreground corrects the
  counts regardless.
- **A first post therefore makes TWO fan-outs**, the reload and then the alert,
  and answers with the announcement's counts plus a nested `reload: {devices,
  delivered, outOfZone}`. It reads like one push too many until you check which
  API each half reaches: `mutable-content: 1` launches the notification service
  extension, and iOS calls `didReceiveRemoteNotification` on a *suspended* app
  only for a payload carrying `content-available: 1`. An alert alone meant the
  extension ran, called `WidgetCenter.reloadAllTimelines()`, and the provider
  re-read a `widget.json` nobody had been woken to rewrite. Compounded by the
  alert being opt-in: for the first post most recipients got no push at all,
  while every later post reached everybody — so the 0→1 transition was the one
  that never propagated.
- **The first-post alert carries `mutable-content: 1`.** It runs the app's
  notification service extension (`NotificationService/`, target
  `SalahBuddyNotify`), whose only job is `WidgetCenter.reloadAllTimelines()`.
  It changes nothing a person sees — the extension hands `request.content`
  straight back — and a device running an older build without the extension
  simply ignores the key. It is the RELIABLE half of the pair above: an alert
  is delivered where a background push is throttled, so the extension gives the
  fast reload and the quiet push gives it something new to read.
- **Realtime publishes `posts` and `custom_challenges` — and deliberately not
  `circle_members` or `excused_days`.** Realtime cannot apply RLS to DELETE
  events (there is no row left to test a policy against), so a delete is
  broadcast to every subscriber in the project carrying the row's primary key.
  For those two tables the primary key IS the private fact: un-marking a rest
  day would announce `(user_id, circle_id, day_key)` product-wide, and a
  departure would announce the user→circle graph. **The client re-fetches the
  roster and the resting flags on a `posts` event or on foreground.** For the
  same reason `posts` keeps the DEFAULT (primary-key) replica identity: walrus
  truncates a delete's `old_record` to the primary key whenever RLS is on, so
  `replica identity full` delivers nothing and costs a full old tuple in the
  WAL on every UPDATE. An undo arrives as an opaque `{id}` the client resolves
  against its own mirror.
- **Invite codes are throttled and format-checked.** 32^6 ≈ 1.07e9 codes is a
  keyspace an online guesser walks in an afternoon, and one hit reads a
  stranger's whole circle. `circles.code` has a CHECK for the six-character
  unambiguous alphabet (an empty code used to be legal, which made
  `join_circle('')` land the caller in whichever circle had claimed it),
  `join_circle` rejects a malformed code before it looks anything up, and
  attempts are charged against an hourly budget. That meter is a SEQUENCE, not
  a table, because every failure path here RAISES and a raise rolls back
  whatever a counter just wrote — `nextval`/`setval` are the only writes
  Postgres does not roll back, so they are the only way to remember a failed
  guess. Known trade-off: the budget is project-global, so a determined
  attacker can spend it and make joins fail for an hour. Per-user accounting
  needs a caller that can commit between attempts (an Edge Function) and is a
  Phase D conversation.
- **The developer time-travel offset is forced to zero while a real circle is
  active** (client-side, SPEC-V4 §3). Posting fictional timestamps to real
  friends would break the very thing time travel exists to test.

---

## Live Activities (SPEC-V5 §6)

A prayer window is a bounded event with a known end and changing state, so it
is the one surface push can keep current without an extension hop and without
the app running: "Asr · 2h 14m left · 3 of 5 prayed", filling in as the circle
posts. The server's half is three things — a table, a push type, and a topic.

### The table

`public.live_activity_tokens` (`20260828000200`). It is **its own table and not
a column on `devices`**, which is the point §6 makes and worth restating:

- `devices.apns_token` is **stable** — one install, one row, for the life of the
  install, and the row *follows* the token when a phone changes hands.
- ActivityKit's tokens are **ephemeral**. An `update` token is minted when an
  activity starts and is dead the moment it ends (five a day per phone if every
  window gets one; ~8h is ActivityKit's own cap). A `start` (push-to-start)
  token belongs to the app rather than to any activity, but it still rotates.

Hanging either off `devices` would mean a column that is NULL for most rows,
rewritten five times a day, and whose staleness breaks the ordinary alert path
when it is cleared wrong.

Shape, RLS and grants follow `devices` exactly: the token is the primary key,
`live_activity_tokens_all` is `user_id = auth.uid()`, `authenticated` holds
table-wide SELECT/DELETE and **column-scoped** INSERT/UPDATE. `expires_at`,
`created_at` and `updated_at` are outside that list — `expires_at` is the
sweep's clock, and a client that could push its own out to 2126 would park a
dead token on the fan-out's books forever. `register_live_activity_token(...)`
is the SECURITY DEFINER reclaim, same delete-then-insert as `register_device`,
plus one extra delete: registering an `update` token drops any other row this
user holds for the same `(day_key, prayer)`, so a phone that restarts an
activity never leaves the old one taking a push per post.

**Cleanup, two clocks.** Window close is the client's and is the fast path: the
app ends its activity and DELETEs its own row (the policy scopes that to its
own rows, so no RPC is needed). Expiry is the backstop for every phone that
never came back — uninstalled, flat battery, signed out offline, killed
mid-window: rows default to `now() + 12 hours` (against ActivityKit's ~8h
lifetime) and `purge_expired_live_activity_tokens()` collects them. The nightly
`retention` function calls it last, and never fatally — a token sweep that
failed must not turn a successful photo sweep into a 500 the scheduler retries.
`delete_account()` was **replaced** in the same migration to delete these rows:
it enumerates tables by hand and leaves the `auth.users` row alone, so `on
delete cascade` covers nothing, and without that line a deleted account would
leave live push addresses behind. Test 30 pins it.

### Who starts a Live Activity — the decision, and why

Push-to-start fires when a window OPENS, and **no server event marks that**.
Three options were on the table; the third is what shipped.

1. **A scheduled invocation.** Rejected, and not on cost grounds. To know when
   anyone's window opens, the server would need that person's prayer times —
   which are derived on-device from coordinates, calculation method and madhab
   (Adhan). The backend holds no coordinates today and this is not a good reason
   to start: a new class of personal data, for every user, so that a Lock Screen
   can appear a few minutes earlier.
2. **`notify` gains a `kind: "window"`.** Rejected as circular. The client that
   could POST it is a client that is *running* — and a running client starts its
   own activity locally, with no push and no round trip. It would buy nothing.
3. **Client-assisted start.** Shipped. The app starts the activity when it runs
   (`LiveActivityController.apply`, from the same `publishWidgetSnapshot` that
   writes `widget.json`), and registers that activity's update token — with the
   window's own `ends_at`. From then on the SERVER does the half it can do
   honestly: it moves the activity as the circle posts, with the app closed,
   which is what §6 wanted push for in the first place.

**The honest gap:** an activity does not exist until the app has run inside the
window. A phone that has not been opened since Asr came in gets no Lock Screen
countdown, only the ordinary §5 alert. Two things soften it — the app runs on
every §5 quiet reload push, i.e. every time a friend posts, and on every
foreground — but it is a gap, not a rounding error, and it is the price of not
holding everybody's prayer times on a server.

**The gap at the OTHER end, which is the same gap.** §6 says the activity ends
"itself when the window closes", and nothing schedules that either. `end()` is
reachable only from `LiveActivityController.apply`, which runs from
`AppState.publishWidgetSnapshot` — so the app has to be running — or from the
server's `end` push, which only fires as a side effect of somebody else posting.
ActivityKit offers no request-time dismissal date, and `ActivityContent`'s
`staleDate` only tells iOS to dim the card, not to retire it. So: Fajr closes at
06:40, the phone is not picked up, nobody in the circle posts afterwards, and the
Lock Screen reads "Fajr · window closed" until iOS's own ~8h/12h limits collect
it. Softened by the same two things as the start gap (the app runs on every quiet
reload push and on every foreground, and either one ends it), and by the
`ends_at` the fan-out holds — but it is the same shape of gap and it is here for
the same reason: a window's boundaries are a device's fact, not the server's.

**Push-to-start tokens are registered and stored anyway.** They are the one
input a server-side start would need that cannot be reconstructed later, and the
registration path is the half only a real device can prove. Nothing spends one:
`notify` filters to `kind = 'update'`, and `liveactivity_test.ts` asserts a
start token is never pushed to. The day the server can name a window's end
honestly, this is a four-line change.

### The push itself

`sendAPNs` already took a `pushType`. Two things had to move:

- **The topic.** `apns-topic` was the bare bundle id — §1 flagged it as the one
  line that assumed one. A Live Activity is a different endpoint of the same
  app: `<bundle id>.push-type.liveactivity`. `apnsTopic()` is that rule, pure
  and idempotent (an `APNS_BUNDLE_ID` somebody has already suffixed by hand is
  not suffixed twice). Get it wrong and Apple answers 400/TopicDisallowed, which
  from the outside is indistinguishable from a push key that was never
  configured.
- **The payload.** `_shared/liveactivity.ts` builds the `aps` block ActivityKit
  decodes into `PrayerWindowAttributes.ContentState`
  (`Sources/Shared/PrayerWindowActivity.swift`). There is no reply on that path:
  a shape that disagrees is a push that does nothing, silently, forever. Hence
  three rules on both sides — no dates (every instant is seconds since 1970,
  because two JSON decoders we do not control would otherwise have to agree on
  a date strategy), `tier` as a bare string (an unknown tier costs a colour, not
  the push), and every field decoding with a default.

**4 KB, and a payload one byte over is rejected whole.** `LIVE_ACTIVITY_FACE_CAP`
bounds the face COUNT, which does not bound the bytes — a name is user-supplied
text. `buildLiveActivityPush` therefore trims: faces go one at a time, oldest
first, until it fits, and the counts (which are the point of the surface) are
never what gets dropped. The reply reports `liveActivity.facesDropped`, which is
zero in every ordinary circle and the only warning that somebody's Lock Screen
is showing fewer people than it should.

**What the fan-out does, per post.** Roster, then tokens, and it stops there if
nobody in the circle has an activity for this window — the window read and the
profile read are two more round trips inside one invocation's wall clock. When
there are activities: the poster is excluded (their own phone is running and
moves its own activity locally, through the same `publishWidgetSnapshot` path);
the same zone filter as the alert applies (`_shared/zones.ts` — an activity on a
phone whose local day has moved past this window is about a prayer that is over
there); activities whose `ends_at` has passed are **ended** rather than moved,
with a five-minute dismissal, and their rows dropped; and `youLogged` is the
only per-phone field, so at most two payloads are built per event and the tokens
are grouped under them rather than one push being built per person.

---

## Retention

Photos are the only heavy, personal thing here, so they age out.

**Every path that can detach a photo records it first.** An AFTER trigger on
`posts` writes `old.photo_path` into `photo_tombstones` on DELETE and on any
change of the column — so undo, `delete_account()`, a replaced photo and the
sweep itself all leave the path behind. Without it the only reference to a
Storage object dies with the row: a deleted account's prayer photos would sit
in the bucket forever, unreachable by any sweep and readable by every remaining
member of the circle. A tombstoned path also stops being readable *immediately*
— the storage SELECT policy consults `photo_is_pending_deletion()` — so §4's
"deletion purges immediately" is true of the read, not just eventually of the
bytes.

`purge_expired_photo_rows(p_days int default 30, p_limit int default 500)`
(SECURITY DEFINER, `service_role` only):

1. nulls `posts.photo_path` for posts older than `p_days` (the trigger
   tombstones each path),
2. purges a departed member's footprint — posts, resting days, recovery total,
   custom challenges — once `departure_grace_days()` (7) has passed since they
   left, which is §2's "until the week ends" without the server ever having to
   derive a week boundary in somebody else's timezone,
3. deletes `nudges` older than 30 days — they are rate-limit tokens, litter
   once the window is gone,
4. deletes ownerless `excused_days` / `recovery_weeks` **scoped to the row's own
   circle** and only after 30 days. Both halves matter: "is this user in *a*
   circle" let a member who moved from A to B keep rendering resting days to
   circle A forever, and no age guard meant a leaver's resting flags vanished
   the instant they left while their posts stayed — turning a gentle "resting"
   into a wall of plain misses for the circle they just left,
5. deletes circles nobody is in any more (they cascade, and an abandoned circle
   otherwise keeps its invite code alive against the code space forever),
6. **returns a bounded batch of pending Storage paths** from `photo_tombstones`.

It ages off `created_at`, the server's own clock — never `logged_at`, which is
client-supplied and therefore not a fact about when we stored anything. That is
only true because `created_at` is not writable: the column-scoped grants keep
`authenticated` off it, and a BEFORE UPDATE trigger pins it against the
service-role client too.

The `retention` edge function orchestrates it: `claim_retention_run()` first (a
single-row lease, so two overlapping cron ticks cannot both purge and a
signed-in developer cannot hammer it), then the SQL, then
`storage.remove(paths)` in chunks of 100 — and then `confirm_photo_deletions()`
for each batch Storage actually accepted. **Confirm-after-delete is what makes
the sweep resumable**: a failed batch, or a run the wall clock kills mid-loop,
leaves those paths on the tombstone list and the next tick picks them up.
Returning the paths from the same statement that erased them (the previous
shape) lost them permanently on any partial failure. `p_limit` bounds a run so
the first sweep after a long gap cannot return an unbounded set and guarantee
the timeout it exists to avoid.

Leaving a circle keeps your posts for the rest of the week (the circle's week
stays coherent) and then purges them; `delete_account()` purges everything you
own immediately, photos included.

---

## Scheduled maintenance

`.github/workflows/maintenance.yml`, nightly at 09:17 UTC plus a manual
`workflow_dispatch`. It POSTs `retention`, then `sweep-orphans`, then counts the
reports nobody has triaged. Until this existed nothing called either function —
`grep functions.invoke Sources/` finds only `notify` — so the ~30-day photo
promise had no caller at all.

**Why a workflow and not `pg_cron` + `pg_net`.** Neither extension exists in the
sandbox, so that route can only be configured by hand against the live database
and only verified there — a scheduler nobody can read in the repo, review in a
PR, or test before it runs. A workflow file is all three, and its runs leave a
log. The cost is that GitHub disables a scheduled workflow after 60 days of repo
inactivity; if the sweeps ever go quiet, check that first.

Public-repo safety is the same contract `backend.yml` keeps: `schedule` +
`workflow_dispatch` only (cron fires on the DEFAULT branch and nowhere else, and
there is no `pull_request` trigger to hand a fork anything), secrets reach the
shell through `env:` and never through `${{ }}` inside a `run:`, and the project
URL is masked before the first request.

**It holds the service-role key, and it is the only thing that does.** Both
functions require the raw `SUPABASE_STAGING_SERVICE_ROLE_KEY` as the bearer:
`isServiceRoleToken()` compares it verbatim against the value the platform
injects and deliberately does not trust a decoded `role` claim, because that
claim is what unlocks retention's destructive `days` knob.

**Which key, exactly — this cost half an hour on 2026-08-28.** Copy the
**`default` secret key (`sb_secret_…`) from Project Settings → API Keys →
"Publishable and secret API keys"**. This project has moved to the new API-key
system, so that value — NOT the legacy `service_role` JWT — is what the platform
injects as `SUPABASE_SERVICE_ROLE_KEY`. The legacy JWT on the "Legacy anon,
service_role API keys" tab is still valid enough for the gateway to let it
through and is then **refused by our own comparison with a 403**, which reads
exactly like a broken deploy. If you ever see a 403 from `sweep-orphans` with a
key you are sure of, that is this. (Verified against the live project: the
legacy `service_role` JWT 403s, `sb_secret_…` returns 200.) Not a personal
access token and not the publishable key either. Do not reach for `--no-verify-jwt`
while wiring this up, and never give this secret to the smoke job: a proof that
bypasses RLS proves nothing.

Two details in the job are load-bearing:

- **The retention call drains, and knows when to stop.**
  `purge_expired_photo_rows` is bounded at 500 paths per call, so a full batch is
  the signal that a backlog exists; the job re-POSTs (up to five passes) with
  `minIntervalMinutes: 0` to step past the lease it just took. That is safe
  because the passes are strictly sequential inside one job and the workflow's
  `concurrency` group keeps two jobs apart — the lease exists to stop overlapping
  ticks, not sequential ones. The FIRST pass always uses the default one-hour
  lease, so a manual run minutes after the nightly one correctly comes back
  `claimed_recently` instead of sweeping twice.
- **Only named numeric fields are printed.** The functions answer in counts by
  design, but this log is readable by anyone on the internet, so the job never
  `jq .`s a whole body. Error bodies are the exception and they are safe by
  construction: `http.ts` answers 5xx with a bare machine code and 4xx with a
  message written for the caller.
- **The report count is counts-only by return type, not by discipline.** It
  calls `backend/scripts/triage_reports.sh counts`, which calls
  `public.open_report_stats()` — two integers, and no column that could carry a
  reason, a path, a name or an id. Its stderr is discarded, because the CLI's
  failure messages quote the project's error bodies and this log is forever.
  When anything is open the step raises a `::warning` with the count and the
  age; what the reports SAY is read at a terminal (see "Reporting a photo →
  Triage"). It runs as an `always()` step so a failed photo sweep cannot make a
  guideline 1.2 obligation go unmentioned.

---

## Sweeping orphaned accounts

`delete_account()` erases every row a user owns and then stops: removing the
`auth.users` row needs the service-role admin API, which no client holds, and the
app signs out the moment the RPC returns. The shells accumulate — one per real
deletion, three per staging push from the smoke job's throwaway users.
`supabase/functions/sweep-orphans/` is the admin half.

**Service-role only**, unlike `retention`. A signed-in developer may force a
photo sweep because that work is a fixed, idempotent cleanup; this one enumerates
every account in the project on every call, which is both a real cost and a shape
no user session should be able to ask for. Anything that is not the service-role
key gets a `403`.

**Report is the default.** A bare POST counts what it *would* delete and deletes
nothing; only `{"apply": true}` arms it. The scheduled run stays in report mode
until the repo variable `SUPABASE_STAGING_USER_SWEEP_APPLY` is set to `true`, so
a criteria bug surfaces as a number nobody expected rather than as deleted
accounts. A per-run cap (100) bounds the blast radius even then.

### Why the criteria cannot delete a real account

The rules live in `_shared/sweep.ts` and are all ANDed, and every one of them is
a reason to KEEP a row — so adding a rule can only ever shrink the delete set.
The first is the load-bearing one:

1. **No `public.profiles` row.** `on_auth_user_created` is an AFTER INSERT
   trigger on `auth.users` that writes a profile for every account ever created,
   so a live account HAS one. `authenticated` holds no DELETE grant on `profiles`
   (it gets SELECT plus column-scoped INSERT/UPDATE and nothing else — SQL test
   12 pins that matrix in both directions), so no client can drop its own profile
   and keep its account. The only statement in the system that deletes one is
   `delete_account()`. No profile means the human asked us to erase them.
2. **No `circle_members`, `posts` or `devices` row either.** Three more of the
   tables `delete_account()` empties; any one of them still holding a row is
   proof this is not a finished deletion, whatever the profile says.
3. **Older than 30 days** (floor 7, however the body is fat-fingered), **and**
   no sign-in and no `updated_at` touch inside that same window.

A timestamp that cannot be read is a keep, never a sweep — "I do not know how old
this row is" must never resolve to "delete it" — and a brand-new signup that has
not finished onboarding is protected twice over, by its profile and by its age.

**What is deliberately not a criterion: the email address.** "Delete everything
matching `salahbuddy-ci-*`" is the obvious shortcut and it is the one rule here
that could take a real person with it — one typo in the pattern, or one human who
signs up with a similar address. The rules above reach the CI users anyway (they
call `delete_account()` on their way out, so they clear 1-2 immediately and 3
thirty days later) and they reach genuinely deleted accounts too, which a pattern
never would.

The ownership lookups are paged with `collectOwners`, and that paging is part of
the safety argument rather than a performance detail: a naive
`select … in (ids) limit N` lets one member with more than N posts fill the page
on their own, leaving every other id unmentioned — and "unmentioned" is exactly
what the caller reads as "owns nothing". A full page therefore proves nothing and
is always followed by another ask; only a short page proves every remaining id
was considered. `tests/deno/sweep_test.ts` hammers that case offline.

**The circles those users created need no separate sweep.** Once the last
membership goes the circle is empty, and retention's job 3b drops empty circles
seven days later. Deleting the shell is also what finally anonymises anything
they reported: `reports.reporter_id` is `ON DELETE SET NULL` precisely so the
complaint survives the reporter.

---

## Reporting a photo

App Store guideline 1.2 wants a way to flag user-generated content before the
app is public, and SPEC-V4 §4 parks exactly that: a **report** action on any
buddy photo, with **leaving the circle as the block mechanism**. `reports` is
the server half — `20260821000700_reports.sql`.

```
id               uuid    client-generated (like posts.id), default gen_random_uuid()
reporter_id      uuid    -> auth.users     ON DELETE SET NULL
post_id          uuid    -> public.posts   ON DELETE SET NULL
circle_id        uuid    -> public.circles ON DELETE SET NULL
reported_user_id uuid    -> auth.users     ON DELETE SET NULL   (pinned to posts.user_id)
photo_path       text    nullable          (pinned to posts.photo_path)
reason           text    nullable, <= 500 chars
created_at       timestamptz  server-owned
handled_at       timestamptz  server-owned, NULL = open        (20260828000100)
handled_action   text    'photo_removed' | 'dismissed', NULL = open
unique (reporter_id, post_id)
check  ((handled_at is null) = (handled_action is null))
```

| role | privileges on `public.reports` |
|---|---|
| `anon` | none — explicitly revoked |
| `authenticated` | `INSERT (id, reporter_id, post_id, circle_id, reported_user_id, photo_path, reason)` — column-scoped, and nothing else |
| `service_role` | `SELECT, INSERT, UPDATE, DELETE` (table-wide, so it covers columns added later) |

That column list is why `20260828000100` needed no new revoke: `handled_at` and
`handled_action` were added by `ALTER TABLE`, which does **not** re-run the
project's default privileges, and the INSERT grant beside them names its columns
one by one. A client can neither read a report's disposition nor write one, and
test 12 pins that column by column in both directions.

**The reporter writes and cannot read.** That asymmetry is the design. A circle
is eight people who know each other, so a readable `reports` table is an
enumeration of *who reported whom*: one `select *` and a member learns that
three of their friends flagged the same photo, or that somebody flagged theirs.
There is no UPDATE or DELETE either — a report is a fact that was filed, not a
message to be edited or withdrawn, and "I can see my own row" is one widened
policy away from "I can see yours". RLS carries a single INSERT policy and no
others, so even a mistakenly widened grant still reads zero rows.

The policy re-derives the subject from the database rather than trusting the
body (the rule the `notify` function follows): the row's `circle_id` must be the
caller's current circle, and `post_id` must name a post that caller can actually
see. Without that, a member could file reports against any uuid at all, or
attribute one to a circle they have left.

**Nothing that gets deleted takes a report with it.** All three foreign keys are
`ON DELETE SET NULL`, and both alternatives are wrong in opposite directions:

- `CASCADE` from `posts` would hand the reported member a retraction button —
  undo is a button in the app, so "report me and I'll tap undo" erases the
  complaint before a human reads it.
- `NO ACTION` (the default) fails the other way: the post could no longer be
  deleted while a report pointed at it, so undo, `delete_account()` and the
  retention sweep would start erroring on precisely the rows a moderator cares
  about. A reported photo would become the one photo nobody can remove — kept
  alive in the bucket by the complaint against it.

`SET NULL` keeps both promises: the delete proceeds untouched and the report
survives it.

**And what survives has to still name somebody.** `SET NULL` on its own only
saved the ROW — `post_id` went null and triage was left with a timestamp, a
reason and nobody to answer for it, so a member could defeat every report
against them by tapping undo. `20260821000800_reports_subject.sql` gives the
report its own copy of the subject: `reported_user_id` and `photo_path`, both
**pinned by the insert policy against the `posts` row itself** rather than taken
on trust from the body. A freely-chosen copy would be a way to name a friend in
a complaint they had nothing to do with; the policy requires
`p.user_id = reports.reported_user_id` and `reports.photo_path = p.photo_path`,
and refuses a null subject outright. Test 25 asserts all of it, and the negative
cases were verified by breaking the migration on purpose (a `CASCADE` fails
"deleting the reported post erased the report", a `NO ACTION` fails the delete
itself, and dropping the pin fails "filed a report that named no member").

### Client contract

- **Plain `insert`, and `returning: .minimal`.** `RETURNING` needs SELECT
  privilege, so a default `return=representation` insert is refused outright,
  whole statement, not just the echo.
- **Treat `23505` (unique violation) as "already reported".** `CircleSync`'s
  existing `isUniqueViolation(error)` is the check. Do **not** reach for
  PostgREST's `on_conflict=reporter_id,post_id`: an `ON CONFLICT` *inference*
  clause needs SELECT on the arbiter columns, and those two columns are exactly
  the pair that would publish who reported whom, so the write-only grant and
  that parameter are mutually exclusive by construction. (Test 25 pins both
  halves — the targeted form is refused, the targetless one is not.)
- **Send the subject with it.** `reported_user_id` is the post's author and
  `photo_path` is the post's path; both are re-derived server-side, so sending
  anything else is a `42501`, and sending nothing is one too.
- **Hide the photo locally the moment the report is filed** (SPEC-V4 §4). The
  server does not hide anything for the reporter; nothing here changes what the
  circle sees.
- **Keep the report queued unless the server actually answered.** A `23505` is
  "already reported" (success); a refusal it uttered — `42501`, a post that is
  gone — is final. Everything else (a 502, a paused project, a body that would
  not decode) is transient and must NOT settle the report: the client gives
  those a bounded number of attempts and charges nothing at all for being
  offline. `PhotoReports.outcome(for:)` is that table.

### Triage — reading them, and acting

`backend/scripts/triage_reports.sh` is the desk. Guideline 1.2 does not ask for
a table; it asks for a human who can look at flagged content and act on it, and
until this script existed nothing in the repo could read `reports` at all.

```bash
export SUPABASE_SERVICE_ROLE_KEY=...     # the `default` SECRET key (sb_secret_…),
                                         # API Keys → "Publishable and secret API keys".
                                         # NOT the legacy service_role JWT — it 403s.

./backend/scripts/triage_reports.sh list              # everything still open
./backend/scripts/triage_reports.sh photo   <id>      # a 5-minute signed link — look first
./backend/scripts/triage_reports.sh remove  <id>      # take the photo down, mark handled
./backend/scripts/triage_reports.sh dismiss <id>      # mark handled, remove nothing
./backend/scripts/triage_reports.sh counts            # open=N / oldest_open_hours=N
```

`<id>` is a report id or any unambiguous prefix — `list` prints both. Both
actions confirm first (`remove` wants the short id typed back);
`TRIAGE_ASSUME_YES=1` skips that, and nothing else asks. Prefixes resolve
against the whole open queue plus the most recently handled reports, so an open
report stays actionable no matter how much closed history has piled up behind
it — closed reports are never deleted, and a window of "the oldest N rows"
would eventually contain nothing but history.

**Everything a member wrote is flattened before it is printed.** The reason, the
display name and the photo path are all text somebody chose — `posts.photo_path`
is bare `text` that `authenticated` can write, and `reports_insert` copies it in
verbatim — so all three have their control characters replaced before they reach
your terminal. Otherwise a newline in any of them draws a convincing extra line
inside somebody else's entry (a fake "post gone (undone or swept)" is enough to
talk you out of looking), and an ESC repaints the screen.

**An odd-shaped path stops `photo` and `remove`, never `dismiss`.** The two
commands that splice the path into a Storage URL refuse anything outside the
`<circle>/<user>/<uuid>.jpg` character set rather than build that request — take
the object down in the dashboard's Storage browser instead. `dismiss` builds no
URL, so it stays available in every case: a report that no command can close is
a nightly `Reports awaiting triage` warning forever, with `oldest_open_hours`
climbing, which is a worse outcome than an unusual path.

**The key comes from the environment and nowhere else.** No flag, no config
file, no prompt. The script refuses to start without it, rejects a publishable
key on sight, and never prints it — the headers go to curl through `curl -K -`
so it does not appear in `ps` either. Keep it in the shell you are triaging in
and nowhere this public repo can see.

**It never asks for `reporter_id`.** Not a default, not a flag — the select list
is a single constant at the top of the file and the reporter is always "a
member". Triage is a decision about content; "three of your friends flagged
this" is exactly the sentence the write-only grant exists to make unsayable. It
does count how many open reports name the same *photo*, which is the signal
without the names.

**`remove` is retention's own machinery, run by hand for one photo.** Nothing
new, in this order and for these reasons:

1. `update posts set photo_path = null` — the `posts_tombstone_photo` trigger
   records the path in `photo_tombstones`, and the storage read policy consults
   that list through `photo_is_pending_deletion()`. **This is the step that takes
   the photo away from the circle**, and it is done first for that reason.
   Filtered on the path as well as the post id, so a member who replaced their
   photo between the report and now does not lose the new one instead.
2. delete the object from Storage.
3. `confirm_photo_deletions()` — **only if step 2 succeeded.** A path we could
   not delete stays on the tombstone list and the nightly sweep retries it,
   which is the whole reason that table exists. A Storage failure is therefore
   not fatal here: the photo is already hidden, the bytes are queued, and the
   report is still marked handled.

It does **not** delete the post row. `delete_account()` deletes rows because the
account is going; a moderated photo is one picture, and the prayer it records is
still a fact the circle scored. Retention's job 1 does exactly this UPDATE on a
clock; this is the same thing on a human's say-so.

**Marking handled writes one field.** The script sends `handled_action`; the
`reports_stamp_handled` trigger derives `handled_at` from the server's clock,
the way `touch_updated_at` and `freeze_created_at` do — so an operator's laptop
clock never lands on the one timestamp an App Review question would be about,
and the pair can never fall out of step with its check constraint. Re-running
the same disposition is a no-op; changing it re-dates; setting `handled_action`
back to `null` re-opens the report and clears the stamp.

**Nightly visibility.** `maintenance.yml` calls `counts` after the two sweeps
(as an `always()` step, so a failed photo sweep cannot silence it) and raises a
`::warning` whenever anything is open. It prints **two integers and nothing
else**, and that ceiling is enforced by a return type rather than by a `jq`
filter: `public.open_report_stats()` returns `(open_count, oldest_open_hours)`
and has no column that could carry a reason, a path, a name or an id. The
script's stderr is discarded in that step for the same reason. These logs are
public and permanent; reading what a report *says* is a human at a terminal.

### Two things this deliberately does not do

- **Triage has a deadline.** The reported photo ages out of Storage on the
  normal ~30-day retention clock, so a report older than that points at a post
  whose `photo_path` is already null. The evidence window is the retention
  window, by design — reports are read on a human cadence well inside it, and
  the nightly "oldest open (hours)" is the number that says whether they are.
- **`delete_account()` does not touch `reports`.** Deleting your account must
  not retract a complaint you filed about someone else's photo; the FK
  anonymises it instead, when the orphaned `auth.users` shell is swept (see
  "Sweeping orphaned accounts" — that sweep now exists, but it waits out the
  30-day age rule first). If it is ever turned off and the lingering
  `reporter_id` becomes uncomfortable, the one-line fix is
  `update public.reports set reporter_id = null where reporter_id = v_uid`
  inside the RPC — not a delete.

---

## TODO before production

- [ ] **No production project exists.** The free tier caps the account at two
      active projects and both slots are taken, so
      `SUPABASE_PRODUCTION_PROJECT_REF` / `SUPABASE_PRODUCTION_DB_PASSWORD`
      do not exist (XCODE-CLOUD.md, "Current state"). `backend.yml` therefore
      has no production deploy job — wiring one up is a copy of
      `deploy-staging` with the ref check and secret names swapped, and the
      smoke job must stay pointed at staging (it creates users and posts rows).
- [x] **Set `devices.notify_friend_activity` from the client.** Done in Phase D:
      `PushRegistrar` writes the `AppSettings` toggle into the row through
      `register_device()`, and `AppState.settings.didSet` pushes a change
      straight through rather than waiting for the next foreground.
- [x] **Client: re-fetch the roster and resting flags on a `posts` realtime
      event.** `circle_members` and `excused_days` are deliberately not
      published (see Privacy invariants), so those two are pull, not push.
      Done in Phase D, in the two halves that turned out to be needed. The
      resting flags were already read on every pass — `excused_days` has no
      `updated_at` to filter on, so its window read IS the cheap read. The
      ROSTER was not, and nothing forced a full pull while the app sat open, so
      a member who joined stayed invisible until relaunch: `notify`'s
      `{kind:"join"}` push is now received by `AppDelegate`, decoded to its
      `kind` and handed to `CircleSync` as the same "pull sooner" signal
      realtime raises — one that asks for the reconciling read. A delta also
      promotes itself to that read whenever the roster is older than
      `CircleSyncTuning.reconcileInterval` (10 min), which is the floor under
      the device that never got the push. (A departure raises no event and
      sends no push, so the floor is what notices one MID-SESSION;
      `CircleService.pull()` also re-reads the roster at launch and on every
      foreground.)
- [x] **Add `backend/supabase/.temp/` to `.gitignore`.** Done — `.gitignore`
      line 8 has carried it for a while; this box was just never ticked.
- [x] **Schedule `retention`.** Done: `.github/workflows/maintenance.yml` POSTs
      it nightly (see "Scheduled maintenance"). `pg_cron` + `pg_net` was the
      other option and lost — it can only be configured, and only verified,
      against the live database, so nobody could review it in a PR.
- [x] **Sweep orphaned `auth.users` rows.** Done:
      `supabase/functions/sweep-orphans/`, called by the same nightly job. The
      circles those users created need nothing extra — retention already drops a
      circle nobody is in.
- [x] **Add the `SUPABASE_STAGING_SERVICE_ROLE_KEY` secret.** Done 2026-08-28
      and proven by a `workflow_dispatch` run that swept for real (retention
      pass 1, 27 accounts scanned / 0 deletable, 0 open reports). It is the
      `default` **secret** key (`sb_secret_…`) — see "Which key, exactly" above,
      because the legacy `service_role` JWT is refused with a 403. The same key,
      exported as `SUPABASE_SERVICE_ROLE_KEY` in a local shell, is what runs
      `backend/scripts/triage_reports.sh` — it needs no GitHub secret of its own.
- [ ] **Move the account sweep from report to apply.** Read a few nightly
      reports first — "would delete" against "accounts scanned" and the keep
      tally — then set the repo variable `SUPABASE_STAGING_USER_SWEEP_APPLY` to
      `true`. Until then the shells are counted, not removed.
- [ ] **APNs secrets on the real project** (`supabase secrets set APNS_*`).
      Until then every push path logs and skips, by design.
- [x] **Triage tooling for `reports`.** Done: `backend/scripts/triage_reports.sh`
      lists what is open (subject, photo, age — the reporter is always "a
      member"), signs a 5-minute link so you can look, and closes each one by
      taking the photo down through retention's own tombstone path or by
      dismissing it. `20260828000100_reports_triage.sql` adds the
      `handled_at` / `handled_action` pair that makes "closed" a thing the
      database can say, and `maintenance.yml` warns nightly while anything is
      open. **The service-role key is still needed to run any of it** — see the
      secret below, which the nightly count shares. What remains is a decision,
      not code: how quickly Haashim wants to promise to answer a report, since
      the evidence window is the ~30-day retention clock.
- [ ] **Cross-timezone circles.** Accepted soft spot today. If circles stop
      being same-city, `day_key` has to grow a timezone story.

## Remote config (`app_config`, 20261127000100)

Content and switches that can change without shipping a build. One row per
key, JSON value, edited from the Supabase dashboard (SQL editor or table
editor) — clients can only read it. Readable WITHOUT a session (solo users
need corrected content too), so never put anything private here, and never
anything that changes scoring: every phone scores every friend's posts itself,
so a remotely tuned XP value would split the circle's scoreboard.

The app (`Sources/Core/Sync/RemoteConfig.swift`) fetches it at launch and on
every return to the foreground, caches it in `remote_config.json`, and falls
back to what is compiled in whenever a key is missing or malformed. Set
`min_build` to the lowest CFBundleVersion a value is meant for.

| key | value | effect |
|---|---|---|
| `features` | `{"liveActivities": false, "placesMap": false}` | Switch a feature off. Missing keys mean on. |
| `announcement` | `{"title": "Ramadan Mubarak", "text": "🌙 Set your suhoor alarm", "until": "2027-03-20"}` | A dismissible card at the top of Today, through `until` (inclusive). `title` is optional; a leading emoji becomes the card's badge. |
| `beta_notes` | `"Say salam is in 👋 — try it when a friend joins."` or `{"text": "…"}` | "What's new" on the TestFlight Beta card in Settings. Use `min_build` to aim it at one build. |
| `adhkar.morning`, `adhkar.evening` | `[{"id","arabic","translit","meaning","count"}]` | Replaces that set's list. Keep ids stable — progress is keyed by id. |
| `good_deeds` | `[{"id","emoji","title","arabic"}]` | Replaces the daily good-deeds list. |

```sql
insert into public.app_config (key, value)
values ('announcement', '{"text": "Ramadan Mubarak 🌙", "until": "2027-03-20"}')
on conflict (key) do update set value = excluded.value;
```

## Post locations (`place_lat` / `place_lng`, 20261127000200)

The Circle map. Two decimal places (~1 km), enforced by the column type
(`numeric(_, 2)` rounds whatever arrives), and only on masjid / on-the-go
posts (`posts_place_coordinates_shape`). The exact spot stays on the poster's
phone (`PrayerLog.latitude/longitude`) and is used only for their own Journey
map.

## Journey backup (`journey_state` / `journey_logs`, 20261127000300)

A signed-in person's own history, so a reinstall or a new phone restores it.
On by default once signed in; Settings → Account → "Back up my journey" turns
it off, which deletes both tables' rows for that user (and the iCloud photos).

| Table | One row per | Holds |
|---|---|---|
| `journey_state` | person | `profile` + `settings` — the app's own JSON (XP, streaks, badges, breaks incl. reasons, saved places, preferences) |
| `journey_logs` | prayer log | `data` — one `PrayerLog` as JSON |

- **Owner-only.** RLS `user_id = auth.uid()` for every verb; no circle surface reads these. `updated_at` is the server's (touch trigger, not writable — test 12 pins it).
- **Opaque to the server.** Scoring stays in `GameEngine` on the phone; circle scoreboards read `posts`, never these, so a hand-edited row changes nobody else's view.
- **Size-capped** by CHECK (8 KB a log, 256 KB the state row).
- **`delete_account()`** deletes both (redefined in this migration, keeping 20260828000200's `live_activity_tokens` line).
- Client: `Sources/Core/Sync/JourneyBackup.swift`. A fresh install never uploads before it has checked the account for an existing backup, and only deletes remote logs its own ledger says it uploaded.

### Photos: the person's own iCloud, not this backend

Own prayer photos go to the CloudKit **private** database of container
`iCloud.org.amacvoters.salahbuddymock` (record type `PrayerPhoto`, record name
= photo filename, field `photo` = CKAsset). Client: `PhotoCloudBackup.swift`.
The schema is created automatically in the **Development** environment by the
first upload from a dev build; before an App Store release it must be
**deployed to Production** in the CloudKit Console, or production builds will
fail to save.

## Live Activity push-to-start (2026-11-28)

The Lock Screen card now starts even when the app is closed. Each signed-in
phone uploads its next ~2 days of prayer windows (`set_upcoming_windows`,
times only — no location), and a **pg_cron job every minute** calls
`kick_live_activity_starts()`, which invokes the `live-start` edge function
**only when somebody is due**: a window opened in the last 10 minutes, not
posted, not resting, and the person has a push-to-start token. Claims are
atomic (`claim_due_live_activity_starts`), so nobody is started twice, and a
card the phone started itself is marked with `mark_window_started`.

**One-time setup per project**: the project's URL, which is not a secret but
differs per project. In the SQL editor:

```sql
select vault.create_secret('https://<project-ref>.supabase.co', 'project_url');
```

That is all. **No service role key is stored anywhere** (2026-11-29,
`20261129000100_live_start_keyless.sql`): the migration makes a random token
once, in `internal.live_start_token` (a schema the API does not serve, with
nothing granted to anon/authenticated), and the tick sends it as
`x-live-start-token`. `live-start` runs with `verify_jwt = false` and asks
`live_start_token_ok()` (service_role only) whether the token is right,
refusing anything else; a service role bearer still works for a manual run.
The token can only ask for a pass the job would run within a minute anyway,
it needs no rotation, and it does not depend on Supabase's key format (the
new `sb_secret_` keys are not JWTs). The migration also deletes any
`service_role_key` an earlier setup put in Vault.

Until `project_url` exists the tick does nothing and says why in
`cron.job_run_details`. Check it with `select public.kick_live_activity_starts();` (as service_role).

### One card that moves (2026-11-29)

There is **one** Lock Screen card at a time, and it moves from window to
window instead of a new card stacking under the last. The window the card is
about NOW travels in the content state (`prayer`, `dayKey`, `opensAt`,
`endsAt`, `combinedWith` — all optional; the device overlays them on the
attributes with `PrayerWindowAttributes.current`). So:

- **`live-start`** (`planWindowOpening`), when a window opens: a card already
  running (an `update` token born under 7h ago) is **moved** with an `update`
  push and its row follows (`moveLiveActivityToken`); a card too old to carry
  (iOS retires one ~8h after it starts), of unknown age, or whose window was
  already posted in is **ended at once**; a push-to-start goes out **only when
  nothing was moved**.
- **`notify`** includes the window in every activity push, from the token row
  (`opens_at`/`ends_at`/`combined_with`) — a push without it would snap a moved
  card back to the window it started for.
- **`live_activity_tokens.born_at`** is the card's age. `register_live_activity_token`
  keeps it across re-registration (the app re-registers the same token when it
  moves the card itself) and across token rotation.
- **The app** moves its own card the same way (`LiveActivityPlanner` plans an
  `.update`, not a restart, and only restarts past 7h), adopts a card the
  server pushed, and ends any other card it finds on every publish.

Known gap: a card swiped away while the app is not running leaves a row behind
until the app next runs; within 7h the next window "moves" a card that is no
longer there, so that one window shows none.

### The last fifteen minutes (2026-11-29)

At 15:00 left the card turns apricot with an mm:ss countdown; at 5:00 it
turns terracotta ("Asr is almost over"). The widget picks the stage at render
time (`Sources/Shared/ClosingStage.swift`) — what it needs from the outside is
to be RENDERED at those two moments, and a card nobody updated since its window
opened went stale (its one free re-render) long before.

- **The app** makes the marks stale dates (`LiveActivityPlanner.staleDate`)
  and updates the card when it crosses one, so while it runs, iOS re-renders on
  time by itself.
- **The server** covers the closed app: the same per-minute tick
  (`kick_live_activity_starts`) now also wakes `live-start` when an update token
  is inside its last fifteen minutes, and `claim_due_live_activity_closings`
  hands each card out once per mark (`warned_ends_at` + `warned_stage`, so a
  card moved into the next window starts over). The push is a quiet `update`
  (no alert) stale at the next mark — the buzz is the app's own "Last call"
  local notification, moved from 30 to 15 minutes so the two land together.
- A posted or excused window is never claimed. No new secret, no new schedule:
  migration `20261129000300_live_activity_closing.sql`.
