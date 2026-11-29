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
