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
