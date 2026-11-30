// 2026-11-28 — the Live Activity push-to-start the per-minute job sends.
import assert from "node:assert/strict";
import {
  buildLiveActivityStartPush,
  LIVE_ACTIVITY_ATTRIBUTES_TYPE,
  prayerDisplayName,
} from "../../supabase/functions/_shared/liveactivity.ts";

const opens = 1_800_000_000;
const ends = opens + 4 * 3600;

Deno.test("a start push carries the window as attributes and an empty card", () => {
  const { payload } = buildLiveActivityStartPush({
    prayer: "asr", dayKey: "2026-11-28", opensAtSeconds: opens, endsAtSeconds: ends,
    nowSeconds: opens + 60, prayedCount: 1, memberCount: 4,
    faces: [{ name: "Harun", emoji: "🧢", tier: "onTime" }],
  });
  const aps = payload.aps as Record<string, any>;
  assert.equal(aps.event, "start");
  assert.equal(aps["attributes-type"], LIVE_ACTIVITY_ATTRIBUTES_TYPE);
  assert.deepEqual(aps.attributes, { prayer: "asr", dayKey: "2026-11-28", endsAt: ends, opensAt: opens });
  assert.equal(aps["content-state"].youLogged, false, "it only starts for people who haven't posted");
  assert.equal(aps["content-state"].prayedCount, 1);
  assert.equal(aps["content-state"].updatedAt, opens + 60);
  assert.equal(aps.alert.title, "Asr has come in");
});

Deno.test("it goes stale when +30 XP stops being true", () => {
  const { payload } = buildLiveActivityStartPush({
    prayer: "fajr", dayKey: "2026-11-28", opensAtSeconds: opens, endsAtSeconds: ends,
    nowSeconds: opens, prayedCount: 0, memberCount: 1,
  });
  assert.equal((payload.aps as Record<string, any>)["stale-date"], opens + 3600);
});

Deno.test("prayer names read as the app writes them", () => {
  assert.equal(prayerDisplayName("maghrib"), "Maghrib");
  assert.equal(prayerDisplayName("unknown"), "Prayer");
});

Deno.test("in travel mode the pair starts as one card", () => {
  const { payload } = buildLiveActivityStartPush({
    prayer: "dhuhr", dayKey: "2026-11-28", opensAtSeconds: opens, endsAtSeconds: ends,
    nowSeconds: opens, prayedCount: 0, memberCount: 1, combinedWith: "asr",
  });
  const aps = payload.aps as Record<string, any>;
  assert.equal(aps.attributes.combinedWith, "asr");
  assert.equal(aps.alert.title, "Dhuhr + Asr has come in");
});

// 2026-11-29 — live-start runs with verify_jwt off, so its own check is the
// only door: the database's token, or a service role bearer. Nothing else.
import { FakeSupabase } from "./fake_supabase.ts";
import { authorizeLiveStart } from "../../supabase/functions/live-start/handlers.ts";
import { bearerToken, isServiceRoleToken } from "../../supabase/functions/_shared/auth.ts";
import { HttpError } from "../../supabase/functions/_shared/http.ts";

const SERVICE = "service-role-key-for-tests";

async function attempt(headers: Record<string, string>, tokenOk: boolean | null) {
  const db = new FakeSupabase({});
  if (tokenOk !== null) db.rpcResults.set("live_start_token_ok", { data: tokenOk, error: null });
  try {
    await authorizeLiveStart(new Headers(headers), db.asClient(), SERVICE,
                             isServiceRoleToken, bearerToken);
    return { ok: true as const, db };
  } catch (err) {
    assert.ok(err instanceof HttpError);
    return { ok: false as const, status: (err as HttpError).status, db };
  }
}

Deno.test("the job's token, vouched for by the database, gets in", async () => {
  const r = await attempt({ "x-live-start-token": "abc" }, true);
  assert.equal(r.ok, true);
  assert.deepEqual(r.db.rpcCalls, [{ fn: "live_start_token_ok", args: { p_token: "abc" } }]);
});

Deno.test("a token the database does not recognise is refused", async () => {
  const r = await attempt({ "x-live-start-token": "wrong" }, false);
  assert.equal(r.ok, false);
  assert.equal(r.ok === false && r.status, 403);
});

Deno.test("a failed token check is an error, never a pass", async () => {
  const r = await attempt({ "x-live-start-token": "abc" }, null);
  assert.equal(r.ok, false);
  assert.equal(r.ok === false && r.status, 500);
});

Deno.test("a wrong token is not rescued by a service role bearer", async () => {
  const r = await attempt({ "x-live-start-token": "wrong", Authorization: `Bearer ${SERVICE}` }, false);
  assert.equal(r.ok, false);
});

Deno.test("the service role key still works by hand", async () => {
  const r = await attempt({ Authorization: `Bearer ${SERVICE}` }, null);
  assert.equal(r.ok, true);
  assert.equal(r.db.rpcCalls.length, 0);
});

Deno.test("a user's JWT, or nothing at all, is refused", async () => {
  const user = await attempt({ Authorization: "Bearer some.user.jwt" }, null);
  assert.equal(user.ok === false && user.status, 403);
  const none = await attempt({}, null);
  assert.equal(none.ok === false && none.status, 401);
});

// 2026-11-29 — ONE card that moves. ---------------------------------------

import {
  buildLiveActivityMovePush,
  planWindowOpening,
} from "../../supabase/functions/_shared/liveactivity.ts";

const assertEquals = (a: unknown, b: unknown): void => assert.deepEqual(a, b);
const NOW = Date.parse("2026-11-29T17:00:00Z");
const hoursAgo = (h: number) => new Date(NOW - h * 3600_000).toISOString();

Deno.test("a card already up is MOVED, and no second card is started", () => {
  const plan = planWindowOpening([
    { token: "s", kind: "start" },
    { token: "u", kind: "update", born_at: hoursAgo(2), day_key: "2026-11-29", prayer: "asr" },
  ], NOW);
  assertEquals(plan.move.map((r) => r.token), ["u"]);
  assertEquals(plan.start, []);
  assertEquals(plan.retire, []);
});

Deno.test("a card too old for iOS to keep is ended and a fresh one started", () => {
  const plan = planWindowOpening([
    { token: "s", kind: "start" },
    { token: "old", kind: "update", born_at: hoursAgo(7.5) },
    { token: "legacy", kind: "update" },
  ], NOW);
  assertEquals(plan.retire.map((r) => r.token), ["old", "legacy"]);
  assertEquals(plan.start.map((r) => r.token), ["s"]);
  assertEquals(plan.move, []);
});

Deno.test("a card whose window you already posted in is not moved", () => {
  const plan = planWindowOpening(
    [
      { token: "s", kind: "start" },
      { token: "u", kind: "update", born_at: hoursAgo(1), day_key: "d", prayer: "asr" },
    ],
    NOW,
    (row) => (row as { prayer?: string }).prayer === "asr",
  );
  assertEquals(plan.retire.map((r) => r.token), ["u"]);
  assertEquals(plan.start.map((r) => r.token), ["s"]);
});

Deno.test("nothing running: just the push-to-start", () => {
  const plan = planWindowOpening([{ token: "s", kind: "start" }], NOW);
  assertEquals(plan.start.map((r) => r.token), ["s"]);
  assertEquals(plan.move.length + plan.retire.length, 0);
});

Deno.test("the move push is an update that carries the new window", () => {
  const { payload } = buildLiveActivityMovePush({
    prayer: "maghrib",
    dayKey: "2026-11-29",
    opensAtSeconds: 1000,
    endsAtSeconds: 5000,
    nowSeconds: 1000,
    prayedCount: 1,
    memberCount: 3,
  });
  const aps = payload.aps as Record<string, unknown>;
  assertEquals(aps.event, "update");
  assertEquals(aps["attributes-type"], undefined);
  const state = aps["content-state"] as Record<string, unknown>;
  assertEquals(state.prayer, "maghrib");
  assertEquals(state.dayKey, "2026-11-29");
  assertEquals(state.opensAt, 1000);
  assertEquals(state.endsAt, 5000);
  assertEquals(state.youLogged, false);
  assertEquals(aps["stale-date"], 2000);
});

// ---------------------------------------------------------------------------
// The last fifteen minutes (2026-11-29).
import {
  buildLiveActivityClosingPush,
  buildLiveActivityStartPush as startPush,
  CLOSING_URGENT_SECONDS,
  CLOSING_WARN_SECONDS,
  nextClosingMark,
} from "../../supabase/functions/_shared/liveactivity.ts";

const closeEnds = 1_800_010_000;
const closeOpens = closeEnds - 2 * 3600;

Deno.test("the closing marks are 15:00 and 5:00 left, then nothing", () => {
  assert.equal(nextClosingMark(closeEnds, closeEnds - 3600), closeEnds - CLOSING_WARN_SECONDS);
  assert.equal(nextClosingMark(closeEnds, closeEnds - 600), closeEnds - CLOSING_URGENT_SECONDS);
  assert.equal(nextClosingMark(closeEnds, closeEnds - 60), undefined);
});

Deno.test("the 15:00 push is a quiet update, stale at the 5:00 mark", () => {
  const now = closeEnds - 14 * 60;
  const { payload } = buildLiveActivityClosingPush({
    prayer: "asr", dayKey: "2026-11-29", opensAtSeconds: closeOpens,
    endsAtSeconds: closeEnds, nowSeconds: now, prayedCount: 1, memberCount: 3,
  });
  const aps = payload.aps as Record<string, unknown>;
  assert.equal(aps.event, "update");
  assert.equal(aps.alert, undefined, "the buzz is the app's own last call");
  assert.equal(aps["stale-date"], closeEnds - CLOSING_URGENT_SECONDS);
  const state = aps["content-state"] as Record<string, unknown>;
  assert.equal(state.updatedAt, now);
  assert.equal(state.prayer, "asr");
  assert.equal(state.endsAt, closeEnds);
});

Deno.test("the 5:00 push is stale only when the window closes", () => {
  const { payload } = buildLiveActivityClosingPush({
    prayer: "asr", dayKey: "2026-11-29", opensAtSeconds: closeOpens,
    endsAtSeconds: closeEnds, nowSeconds: closeEnds - 4 * 60, prayedCount: 0, memberCount: 1,
  });
  assert.equal((payload.aps as Record<string, unknown>)["stale-date"], closeEnds);
});

Deno.test("a card started with under 15 minutes of window to go is stale at the next mark", () => {
  const { payload } = startPush({
    prayer: "maghrib", dayKey: "2026-11-29", opensAtSeconds: closeEnds - 20 * 60,
    endsAtSeconds: closeEnds, nowSeconds: closeEnds - 19 * 60, prayedCount: 0, memberCount: 1,
  });
  assert.equal((payload.aps as Record<string, unknown>)["stale-date"], closeEnds - CLOSING_WARN_SECONDS);
});
