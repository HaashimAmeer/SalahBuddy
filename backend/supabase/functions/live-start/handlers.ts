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
  type LiveActivityTokenRow,
  liveActivityTokensFor,
  moveLiveActivityToken,
  postsInWindow,
  profilesFor,
} from "../_shared/db.ts";
import { HttpError } from "../_shared/http.ts";
import {
  buildLiveActivityClosingPush,
  buildLiveActivityMovePush,
  buildLiveActivityPush,
  buildLiveActivityContentState,
  buildLiveActivityStartPush,
  type LiveActivityFace,
  planWindowOpening,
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
  /// 2026-11-29: cards moved into the new window, and old cards ended.
  moved: number;
  retired: number;
  /// 2026-11-29: cards sent their 15:00 / 5:00 closing update.
  closing: number;
}

/// A card due its closing push — `claim_due_live_activity_closings`' row.
export interface DueClosing {
  token: string;
  user_id: string;
  day_key: string;
  prayer: string;
  opens_at: string | null;
  ends_at: string;
  combined_with: string | null;
  environment: string;
  utc_offset: number | null;
  stage: number;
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
  const opened = due.length === 0
    ? { ok: true as const, due: 0, tokens: 0, delivered: 0, moved: 0, retired: 0 }
    : await openWindows(admin, due, now);
  const closing = await sendClosings(admin, now);
  return {
    ...opened,
    delivered: opened.delivered + closing.delivered,
    closing: closing.sent,
  };
}

/// 2026-11-29 — the 15:00 and 5:00 marks. Claimed atomically (each card, each
/// mark, once), then one quiet update per card so the widget re-renders into
/// the apricot / terracotta countdown on a Lock Screen the app never woke.
async function sendClosings(
  admin: Client,
  now: number,
): Promise<{ sent: number; delivered: number }> {
  const { data, error } = await admin.rpc("claim_due_live_activity_closings", {
    p_now: new Date(now).toISOString(),
  });
  // A failed claim must not cost the window-opening pass that already ran.
  if (error) {
    console.error("live-start: closing claim failed", error.message);
    return { sent: 0, delivered: 0 };
  }
  const rows = (data ?? []) as DueClosing[];
  const nowSeconds = Math.floor(now / 1000);
  let delivered = 0;
  for (const row of rows) {
    const window: DueWindow = {
      user_id: row.user_id,
      day_key: row.day_key,
      prayer: row.prayer,
      opens_at: row.opens_at ?? row.ends_at,
      ends_at: row.ends_at,
      combined_with: row.combined_with,
    };
    const circle = await circleState(admin, window);
    const endsAtSeconds = Math.floor(Date.parse(row.ends_at) / 1000);
    const push = buildLiveActivityClosingPush({
      prayer: row.prayer,
      dayKey: row.day_key,
      opensAtSeconds: row.opens_at ? Math.floor(Date.parse(row.opens_at) / 1000) : 0,
      endsAtSeconds,
      nowSeconds,
      combinedWith: row.combined_with,
      ...circle,
    });
    const summary = await deliverToDevices(
      [{ user_id: row.user_id, apns_token: row.token, environment: row.environment,
         utc_offset: row.utc_offset }],
      push.payload,
      {
        pushType: APNS_LIVE_ACTIVITY_PUSH_TYPE,
        priority: APNS_LIVE_ACTIVITY_PRIORITY,
        expiration: endsAtSeconds,
        onUnregistered: (token) => deleteLiveActivityToken(admin, token),
      },
    );
    delivered += summary.delivered;
  }
  return { sent: rows.length, delivered };
}

async function openWindows(
  admin: Client,
  due: DueWindow[],
  now: number,
): Promise<Omit<LiveStartResult, "closing">> {
  const tokens = await liveActivityTokensFor(admin, due.map((d) => d.user_id));
  let delivered = 0;
  let moved = 0;
  let retired = 0;
  const nowSeconds = Math.floor(now / 1000);

  for (const window of due) {
    const mine = tokens.filter((row) => row.user_id === window.user_id);
    if (mine.length === 0) continue;
    // ONE card (2026-11-29): move the card already there into this window;
    // end the ones too old to move; push a new card only if none was moved.
    const posted = await postedWindows(admin, window.user_id, mine);
    const plan = planWindowOpening(
      mine,
      now,
      (row) => posted.has(`${row.day_key}|${row.prayer}`),
    );
    const circle = await circleState(admin, window);
    const opening = {
      prayer: window.prayer,
      dayKey: window.day_key,
      opensAtSeconds: Math.floor(Date.parse(window.opens_at) / 1000),
      endsAtSeconds: Math.floor(Date.parse(window.ends_at) / 1000),
      nowSeconds,
      combinedWith: window.combined_with ?? null,
      ...circle,
    };
    const expiration = Math.floor(Date.parse(window.ends_at) / 1000);
    const send = (rows: LiveActivityTokenRow[], payload: Record<string, unknown>) =>
      deliverToDevices(
        rows.map((row) => ({
          user_id: row.user_id,
          apns_token: row.token,
          environment: row.environment,
          utc_offset: row.utc_offset,
        })),
        payload,
        {
          pushType: APNS_LIVE_ACTIVITY_PUSH_TYPE,
          priority: APNS_LIVE_ACTIVITY_PRIORITY,
          // Worth nothing once the window is over.
          expiration,
          onUnregistered: (token) => deleteLiveActivityToken(admin, token),
        },
      );

    if (plan.retire.length > 0) {
      // Gone at once, so the fresh card is never shown beside it.
      const end = buildLiveActivityPush({
        event: "end",
        contentState: buildLiveActivityContentState({
          prayedCount: 0,
          memberCount: 0,
          youLogged: false,
          updatedAtSeconds: nowSeconds,
        }),
        timestampSeconds: nowSeconds,
        dismissalSeconds: nowSeconds,
      });
      await send(plan.retire, end.payload);
      for (const row of plan.retire) await deleteLiveActivityToken(admin, row.token);
      retired += plan.retire.length;
    }
    if (plan.move.length > 0) {
      const summary = await send(plan.move, buildLiveActivityMovePush(opening).payload);
      delivered += summary.delivered;
      for (const row of plan.move) {
        await moveLiveActivityToken(admin, row.token, window);
      }
      moved += plan.move.length;
    }
    if (plan.start.length > 0) {
      const summary = await send(plan.start, buildLiveActivityStartPush(opening).payload);
      delivered += summary.delivered;
    }
  }
  return { ok: true, due: due.length, tokens: tokens.length, delivered, moved, retired };
}

/// Which of the windows these cards name the person has already posted in.
async function postedWindows(
  admin: Client,
  userId: string,
  rows: readonly LiveActivityTokenRow[],
): Promise<Set<string>> {
  const days = [...new Set(rows.map((r) => r.day_key).filter((d): d is string => !!d))];
  if (days.length === 0) return new Set();
  const { data, error } = await admin
    .from("posts")
    .select("day_key,prayer")
    .eq("user_id", userId)
    .in("day_key", days);
  // Unknown is "not posted": the card is moved, which is what happened before.
  if (error) return new Set();
  return new Set(
    ((data ?? []) as { day_key: string; prayer: string }[])
      .map((p) => `${p.day_key}|${p.prayer}`),
  );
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
