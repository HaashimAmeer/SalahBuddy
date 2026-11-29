// live-start's handlers — everything but the socket (see notify/ for why the
// split exists: a module with a top-level Deno.serve can't be imported by a
// test that runs without --allow-net).
//
// 2026-11-28. Every minute pg_cron's `kick_live_activity_starts()` calls this
// IF somebody is due. It claims who is due (atomically — two overlapping
// ticks never double-start), then sends each of them a push-to-start for
// their window: the Live Activity appears on a Lock Screen whose app is
// closed. A person whose phone has several push-to-start tokens (several
// devices) gets one on each.

import {
  APNS_LIVE_ACTIVITY_PRIORITY,
  APNS_LIVE_ACTIVITY_PUSH_TYPE,
  deliverToDevices,
} from "../_shared/apns.ts";
import {
  circleIdFor,
  circleMemberIds,
  type Client,
  deleteLiveActivityToken,
  liveActivityTokensFor,
  postsInWindow,
  profilesFor,
} from "../_shared/db.ts";
import { HttpError } from "../_shared/http.ts";
import {
  buildLiveActivityStartPush,
  type LiveActivityFace,
} from "../_shared/liveactivity.ts";

/// 2026-11-29: who may run a pass. The per-minute job sends the token the
/// database made for itself (`x-live-start-token`), which only the database
/// can vouch for; a person running it by hand may still send the service
/// role key as a bearer token. Anything else is refused — the gateway's
/// verify_jwt is off for this function, so this check is the only door.
export async function authorizeLiveStart(
  headers: Headers,
  admin: Client,
  serviceRoleKey: string | undefined,
  isServiceRole: (jwt: string, key?: string) => boolean,
  bearer: (h: string | null) => string | null,
): Promise<void> {
  const token = headers.get("x-live-start-token")?.trim() ?? "";
  if (token !== "") {
    const { data, error } = await admin.rpc("live_start_token_ok", { p_token: token });
    if (error) throw new HttpError(500, "token_check_failed", error.message);
    if (data === true) return;
    throw new HttpError(403, "bad_live_start_token");
  }
  const jwt = bearer(headers.get("Authorization"));
  if (jwt && isServiceRole(jwt, serviceRoleKey)) return;
  throw new HttpError(jwt ? 403 : 401, jwt ? "service_role_required" : "missing_authorization");
}

export interface DueWindow {
  user_id: string;
  day_key: string;
  prayer: string;
  opens_at: string;
  ends_at: string;
  combined_with?: string | null;
}

export interface LiveStartResult {
  ok: true;
  due: number;
  tokens: number;
  delivered: number;
}

export async function runLiveStart(
  admin: Client,
  opts: { now?: number } = {},
): Promise<LiveStartResult> {
  const now = opts.now ?? Date.now();
  const { data, error } = await admin.rpc("claim_due_live_activity_starts", {
    p_now: new Date(now).toISOString(),
  });
  if (error) throw new HttpError(500, "claim_failed", error.message);
  const due = (data ?? []) as DueWindow[];
  if (due.length === 0) return { ok: true, due: 0, tokens: 0, delivered: 0 };

  const tokens = (await liveActivityTokensFor(admin, due.map((d) => d.user_id)))
    .filter((row) => row.kind === "start");
  let delivered = 0;
  const nowSeconds = Math.floor(now / 1000);

  for (const window of due) {
    const mine = tokens.filter((row) => row.user_id === window.user_id);
    if (mine.length === 0) continue;
    const circle = await circleState(admin, window);
    const push = buildLiveActivityStartPush({
      prayer: window.prayer,
      dayKey: window.day_key,
      opensAtSeconds: Math.floor(Date.parse(window.opens_at) / 1000),
      endsAtSeconds: Math.floor(Date.parse(window.ends_at) / 1000),
      nowSeconds,
      combinedWith: window.combined_with ?? null,
      ...circle,
    });
    const summary = await deliverToDevices(
      mine.map((row) => ({
        user_id: row.user_id,
        apns_token: row.token,
        environment: row.environment,
        utc_offset: row.utc_offset,
      })),
      push.payload,
      {
        pushType: APNS_LIVE_ACTIVITY_PUSH_TYPE,
        priority: APNS_LIVE_ACTIVITY_PRIORITY,
        // A start is worth nothing once the window is over.
        expiration: Math.floor(Date.parse(window.ends_at) / 1000),
        onUnregistered: (token) => deleteLiveActivityToken(admin, token),
      },
    );
    delivered += summary.delivered;
  }
  return { ok: true, due: due.length, tokens: tokens.length, delivered };
}

/// "1 of 4 prayed" and the faces, as the card opens. Solo: just you.
async function circleState(
  admin: Client,
  window: DueWindow,
): Promise<{ prayedCount: number; memberCount: number; faces: LiveActivityFace[] }> {
  const circleId = await circleIdFor(admin, window.user_id);
  if (!circleId) return { prayedCount: 0, memberCount: 1, faces: [] };
  const members = await circleMemberIds(admin, circleId);
  const posts = await postsInWindow(admin, circleId, window.day_key, window.prayer);
  const prayed = [...new Set(posts.map((p) => p.user_id))];
  const profiles = new Map((await profilesFor(admin, prayed)).map((p) => [p.id, p]));
  const faces: LiveActivityFace[] = [];
  const seen = new Set<string>();
  for (const post of posts) {
    if (seen.has(post.user_id)) continue;
    seen.add(post.user_id);
    const profile = profiles.get(post.user_id);
    faces.push({
      name: (profile?.name ?? "").trim() || "Friend",
      emoji: profile?.avatar_emoji ?? "🙂",
      tier: post.tier,
    });
  }
  return { prayedCount: prayed.length, memberCount: Math.max(1, members.length), faces };
}
