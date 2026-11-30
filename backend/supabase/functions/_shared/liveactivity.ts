// SPEC-V5 §6 — the shape of a Live Activity, as the SERVER has to spell it.
//
// This module is the mirror of `Sources/Shared/PrayerWindowActivity.swift`, and
// the two are a wire contract in the strictest sense in this repo: ActivityKit
// decodes `aps["content-state"]` straight into `PrayerWindowAttributes
// .ContentState` on the device, and a mismatch is not an error anybody sees. It
// is a push that silently does nothing. There is no reply, no log, no 4xx — the
// activity just never moves.
//
// Three rules follow from that, and every one of them is a decision:
//
//   * **No dates.** Every instant here is a NUMBER of seconds since 1970, and
//     the Swift side declares the same fields as `Double`. Two JSON decoders we
//     do not control (ours, and ActivityKit's) would otherwise have to agree on
//     a date strategy, which is exactly the kind of agreement that holds until
//     an OS update.
//   * **`tier` is a bare string**, not an enum, on both sides. A tier this
//     build has never heard of must cost the colour of one chip, never the
//     whole push — the same call `WidgetSnapshot.Post`'s decoder makes.
//   * **Everything is optional on the way in.** The app and the extension are
//     versioned separately from this function; a field added here reaches a
//     phone running last month's build, and it has to be ignored rather than
//     fatal.
//
// PURE — no clock, no network, no Deno APIs — so `tests/deno/liveactivity_test.ts`
// exercises the whole of it offline.

import {
  apnsPayloadBytes,
  buildLiveActivityPayload,
  fitsLiveActivityBudget,
  type LiveActivityEvent,
  LIVE_ACTIVITY_PAYLOAD_LIMIT,
} from "./apns.ts";

/// The Swift type ActivityKit is asked to decode `attributes` into. It is a
/// TYPE NAME crossing a wire: rename `PrayerWindowAttributes` on the Swift side
/// and every push-to-start silently stops working, which is why it is spelled
/// once, here, with this comment attached to it.
export const LIVE_ACTIVITY_ATTRIBUTES_TYPE = "PrayerWindowAttributes";

/// How many faces the content state carries. Four, matching
/// `WidgetSnapshot.postCap` and §3's 4-up row — the Dynamic Island's compact
/// presentation shows fewer still, and a Live Activity is not a feed.
export const LIVE_ACTIVITY_FACE_CAP = 4;

/// One person in the circle who has prayed this window. Emoji, name, tier —
/// §6's whole vocabulary ("emoji/names/counts/tier colours only"). There is no
/// photo field and there cannot be one: a 4 KB payload holds no picture, and
/// §7 forbids a second photo store, so the Lock Screen draws what is already in
/// the shared container or it draws an emoji.
export interface LiveActivityFace {
  name: string;
  emoji: string;
  tier: string;
}

export interface LiveActivityContentState extends Record<string, unknown> {
  prayedCount: number;
  memberCount: number;
  /// Whether THIS recipient has prayed. It is the one field that differs per
  /// phone, which is why the fan-out builds at most two payloads per event and
  /// groups the tokens under them rather than sending one payload to everybody.
  youLogged: boolean;
  faces: LiveActivityFace[];
  /// Seconds since 1970. Not the push's timestamp (that is `aps.timestamp`,
  /// which ActivityKit uses to discard out-of-order updates) — this is what the
  /// activity may show a person as "as of".
  updatedAt: number;
  /// 2026-11-29 — the window the card is about NOW. One card moves from window
  /// to window (`PrayerWindowAttributes.current` on the device), so every push
  /// that knows the window says it; one that leaves it out shows the window the
  /// card was STARTED for. All optional, all numbers.
  prayer?: string;
  dayKey?: string;
  opensAt?: number;
  endsAt?: number;
  combinedWith?: string;
}

/// The window a pushed content state is about.
export interface LiveActivityWindow {
  prayer: string;
  dayKey: string;
  opensAtSeconds?: number;
  endsAtSeconds: number;
  combinedWith?: string | null;
}

export interface LiveActivityAttributes extends Record<string, unknown> {
  prayer: string;
  dayKey: string;
  /// Seconds since 1970. See the module note on why nothing here is a date.
  endsAt: number;
  /// Seconds since 1970, when the window OPENED. Optional: the client decodes
  /// a missing one as 0 and draws no progress bar, which is the honest answer
  /// — a bar needs both ends. Send it whenever the caller knows it.
  opensAt?: number;
  /// 2026-11-28: travel mode's folded prayer ("asr" under a dhuhr window).
  combinedWith?: string;
}

export function buildLiveActivityAttributes(opts: {
  prayer: string;
  dayKey: string;
  endsAtSeconds: number;
  opensAtSeconds?: number;
  combinedWith?: string | null;
}): LiveActivityAttributes {
  const attributes: LiveActivityAttributes = {
    prayer: opts.prayer,
    dayKey: opts.dayKey,
    endsAt: Math.floor(opts.endsAtSeconds),
  };
  // Omitted rather than zeroed when unknown: the field is optional on both
  // sides, and a 0 would mean "opened in 1970" to a client that trusted it.
  if (opts.opensAtSeconds !== undefined && opts.opensAtSeconds > 0) {
    attributes.opensAt = Math.floor(opts.opensAtSeconds);
  }
  if (opts.combinedWith) attributes.combinedWith = opts.combinedWith;
  return attributes;
}

export function buildLiveActivityContentState(opts: {
  prayedCount: number;
  memberCount: number;
  youLogged: boolean;
  faces?: readonly LiveActivityFace[];
  updatedAtSeconds: number;
  window?: LiveActivityWindow | null;
}): LiveActivityContentState {
  const state: LiveActivityContentState = {
    // Non-negative and ordered, because the device draws a progress track off
    // these two and a count above its own total is a ring past full.
    prayedCount: Math.max(0, Math.trunc(opts.prayedCount)),
    memberCount: Math.max(0, Math.trunc(opts.memberCount)),
    youLogged: opts.youLogged,
    faces: (opts.faces ?? []).slice(0, LIVE_ACTIVITY_FACE_CAP).map((face) => ({
      name: face.name,
      emoji: face.emoji,
      tier: face.tier,
    })),
    updatedAt: Math.floor(opts.updatedAtSeconds),
  };
  const w = opts.window;
  if (w && w.prayer && w.dayKey && w.endsAtSeconds > 0) {
    state.prayer = w.prayer;
    state.dayKey = w.dayKey;
    state.endsAt = Math.floor(w.endsAtSeconds);
    if (w.opensAtSeconds !== undefined && w.opensAtSeconds > 0) {
      state.opensAt = Math.floor(w.opensAtSeconds);
    }
    if (w.combinedWith) state.combinedWith = w.combinedWith;
  }
  return state;
}

/// The whole push, trimmed until Apple will accept it.
///
/// **Why trimming and not just a cap.** `LIVE_ACTIVITY_FACE_CAP` bounds the
/// COUNT; it does not bound the bytes, and a name is user-supplied text of
/// unbounded length. Four people called something long, in a script where one
/// glyph is four UTF-8 bytes, is a payload Apple rejects WHOLE
/// (413/PayloadTooLarge) — the activity would simply stop updating for that
/// circle, for that window, with nothing to see but a 413 in a log nobody
/// reads. So the counts, which are the point, are never what gets dropped: the
/// faces go one at a time, oldest first, and the last resort is a payload with
/// no faces at all — which still says "3 of 5 prayed".
export function buildLiveActivityPush(opts: {
  event: LiveActivityEvent;
  contentState: LiveActivityContentState;
  timestampSeconds: number;
  attributes?: LiveActivityAttributes;
  staleSeconds?: number;
  dismissalSeconds?: number;
  data?: Record<string, unknown>;
  alert?: { title: string; body: string };
}): { payload: Record<string, unknown>; bytes: number; facesDropped: number } {
  let faces: LiveActivityFace[] = [...opts.contentState.faces];
  let dropped = 0;
  for (;;) {
    const payload = buildLiveActivityPayload({
      event: opts.event,
      contentState: { ...opts.contentState, faces },
      timestampSeconds: opts.timestampSeconds,
      attributesType: opts.attributes
        ? LIVE_ACTIVITY_ATTRIBUTES_TYPE
        : undefined,
      attributes: opts.attributes,
      staleSeconds: opts.staleSeconds,
      dismissalSeconds: opts.dismissalSeconds,
      data: opts.data,
      alert: opts.alert,
    });
    if (fitsLiveActivityBudget(payload) || faces.length === 0) {
      return {
        payload,
        bytes: apnsPayloadBytes(payload),
        facesDropped: dropped,
      };
    }
    faces = faces.slice(0, faces.length - 1);
    dropped++;
  }
}

/// 2026-11-28 — the push that puts the card on a Lock Screen whose app is
/// closed, sent by `live-start` the minute a window opens.
///
/// The stale date is the end of the window's FIRST quarter: the card names
/// "+30 XP", which stops being true then, and a stale card switches to
/// "Pray before …" on its own (the app moves it on when it next runs).
export function buildLiveActivityStartPush(opts: {
  prayer: string;
  dayKey: string;
  opensAtSeconds: number;
  endsAtSeconds: number;
  nowSeconds: number;
  prayedCount: number;
  memberCount: number;
  faces?: readonly LiveActivityFace[];
  combinedWith?: string | null;
}): { payload: Record<string, unknown>; bytes: number; facesDropped: number } {
  const { staleSeconds, alert, window } = windowOpening(opts);
  return buildLiveActivityPush({
    event: "start",
    attributes: buildLiveActivityAttributes({
      prayer: opts.prayer,
      dayKey: opts.dayKey,
      endsAtSeconds: opts.endsAtSeconds,
      opensAtSeconds: opts.opensAtSeconds,
      combinedWith: opts.combinedWith,
    }),
    contentState: buildLiveActivityContentState({
      prayedCount: opts.prayedCount,
      memberCount: opts.memberCount,
      youLogged: false,
      faces: opts.faces,
      updatedAtSeconds: opts.nowSeconds,
      window,
    }),
    timestampSeconds: opts.nowSeconds,
    staleSeconds,
    alert,
  });
}

interface WindowOpening {
  prayer: string;
  dayKey: string;
  opensAtSeconds: number;
  endsAtSeconds: number;
  nowSeconds: number;
  prayedCount: number;
  memberCount: number;
  faces?: readonly LiveActivityFace[];
  combinedWith?: string | null;
}

/// What a window opening says, whether it starts a card or moves one: stale
/// at the end of the first quarter (the card names "+30 XP", untrue after),
/// and the same "has come in" alert.
function windowOpening(opts: WindowOpening): {
  staleSeconds: number;
  alert: { title: string; body: string };
  window: LiveActivityWindow;
} {
  const span = Math.max(0, opts.endsAtSeconds - opts.opensAtSeconds);
  const firstDrop = opts.opensAtSeconds + span / 4;
  const name = opts.combinedWith
    ? `${prayerDisplayName(opts.prayer)} + ${prayerDisplayName(opts.combinedWith)}`
    : prayerDisplayName(opts.prayer);
  return {
    // The first XP drop, or the 15:00 mark if that comes sooner (a short
    // window, or a card started late).
    staleSeconds: Math.floor(Math.min(
      firstDrop > opts.nowSeconds ? firstDrop : opts.endsAtSeconds,
      nextClosingMark(opts.endsAtSeconds, opts.nowSeconds) ?? opts.endsAtSeconds,
    )),
    alert: { title: `${name} has come in`, body: "Post when you've prayed" },
    window: {
      prayer: opts.prayer,
      dayKey: opts.dayKey,
      opensAtSeconds: opts.opensAtSeconds,
      endsAtSeconds: opts.endsAtSeconds,
      combinedWith: opts.combinedWith ?? null,
    },
  };
}

/// 2026-11-29 — the push that MOVES the card already on a Lock Screen into
/// the window that just opened: one card, updated, the way a scoreboard moves
/// to the next quarter — instead of a second card under the first.
export function buildLiveActivityMovePush(opts: WindowOpening): {
  payload: Record<string, unknown>;
  bytes: number;
  facesDropped: number;
} {
  const { staleSeconds, alert, window } = windowOpening(opts);
  return buildLiveActivityPush({
    event: "update",
    contentState: buildLiveActivityContentState({
      prayedCount: opts.prayedCount,
      memberCount: opts.memberCount,
      youLogged: false,
      faces: opts.faces,
      updatedAtSeconds: opts.nowSeconds,
      window,
    }),
    timestampSeconds: opts.nowSeconds,
    staleSeconds,
    alert,
  });
}

/// 2026-11-29 — the last fifteen minutes. Mirrors `ClosingStage` in
/// Sources/Shared/ClosingStage.swift: apricot from 15:00 left, terracotta from
/// 5:00. The colour is decided by the widget at render time; what the server
/// owes it is a render AT each mark, which a card nobody touched since the
/// window opened would otherwise never get.
export const CLOSING_WARN_SECONDS = 15 * 60;
export const CLOSING_URGENT_SECONDS = 5 * 60;

/// The next moment after `nowSeconds` the card must look different at —
/// either closing mark — or undefined once both have passed.
export function nextClosingMark(endsAtSeconds: number, nowSeconds: number): number | undefined {
  return [endsAtSeconds - CLOSING_WARN_SECONDS, endsAtSeconds - CLOSING_URGENT_SECONDS]
    .find((mark) => mark > nowSeconds);
}

/// The push sent at a closing mark: a quiet UPDATE (the 15-minute buzz is the
/// app's own "Last call" notification, scheduled on the phone), freshly
/// stamped so the widget renders the countdown, stale at the next mark so the
/// 5:00 change happens even if this push was the last word.
export function buildLiveActivityClosingPush(opts: WindowOpening): {
  payload: Record<string, unknown>;
  bytes: number;
  facesDropped: number;
} {
  const { window } = windowOpening(opts);
  return buildLiveActivityPush({
    event: "update",
    contentState: buildLiveActivityContentState({
      prayedCount: opts.prayedCount,
      memberCount: opts.memberCount,
      youLogged: false,
      faces: opts.faces,
      updatedAtSeconds: opts.nowSeconds,
      window,
    }),
    timestampSeconds: opts.nowSeconds,
    staleSeconds: nextClosingMark(opts.endsAtSeconds, opts.nowSeconds) ?? opts.endsAtSeconds,
  });
}

/// How long one card may be carried from window to window. iOS retires an
/// activity about eight hours after it starts; past seven the next window
/// gets a fresh card (the old one ended at once), never a second one beside it.
export const LIVE_ACTIVITY_MAX_CARRY_SECONDS = 7 * 3600;

/// PURE — what a window opening does with one person's tokens. Cards young
/// enough to carry are MOVED; older ones are ENDED; and only when nothing was
/// moved does a push-to-start go out. Never both a move and a start: that is
/// exactly the second card this exists to stop.
export function planWindowOpening<
  T extends { kind: string; born_at?: string | null },
>(
  tokens: readonly T[],
  nowMs: number,
  /// A card whose window this person already posted in was ended on the phone
  /// ("Posted ✓" goes at once); a row still naming it is one the app could not
  /// delete, and moving a card that is not there would leave no card at all.
  finished: (row: T) => boolean = () => false,
): { move: T[]; retire: T[]; start: T[] } {
  const move: T[] = [];
  const retire: T[] = [];
  for (const row of tokens) {
    if (row.kind !== "update") continue;
    if (finished(row)) {
      retire.push(row);
      continue;
    }
    const born = row.born_at ? Date.parse(row.born_at) : NaN;
    // Unknown birth (an older build's row) is treated as too old: a fresh
    // card costs nothing, a moved card iOS has already retired is no card.
    if (Number.isFinite(born) && nowMs - born < LIVE_ACTIVITY_MAX_CARRY_SECONDS * 1000) {
      move.push(row);
    } else {
      retire.push(row);
    }
  }
  const start = move.length > 0 ? [] : tokens.filter((row) => row.kind === "start");
  return { move, retire, start };
}

export function prayerDisplayName(raw: string): string {
  switch (raw) {
    case "fajr": return "Fajr";
    case "dhuhr": return "Dhuhr";
    case "asr": return "Asr";
    case "maghrib": return "Maghrib";
    case "isha": return "Isha";
    default: return "Prayer";
  }
}

export { LIVE_ACTIVITY_PAYLOAD_LIMIT };
