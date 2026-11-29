// live-start — sends Live Activity push-to-starts for windows that just
// opened (2026-11-28). Called every minute by pg_cron's
// `kick_live_activity_starts()`, and only when somebody is due.
//
// Service-role only: it claims rows for every user in the project, which is
// not a shape a user session may ask for (the same rule as sweep-orphans).

import { bearerToken, isServiceRoleToken } from "../_shared/auth.ts";
import { serviceClient, SUPABASE_SERVICE_ROLE_KEY_ENV } from "../_shared/db.ts";
import {
  errorResponse,
  handleOptions,
  HttpError,
  json,
  requireMethod,
} from "../_shared/http.ts";
import { readEnv } from "../_shared/util.ts";
import { runLiveStart } from "./handlers.ts";

Deno.serve(async (req: Request): Promise<Response> => {
  const preflight = handleOptions(req);
  if (preflight) return preflight;
  try {
    requireMethod(req, ["POST"]);
    const jwt = bearerToken(req.headers.get("Authorization"));
    if (!jwt) throw new HttpError(401, "missing_authorization");
    if (!isServiceRoleToken(jwt, readEnv(SUPABASE_SERVICE_ROLE_KEY_ENV))) {
      throw new HttpError(403, "service_role_required");
    }
    return json(await runLiveStart(serviceClient()));
  } catch (err) {
    return errorResponse(err);
  }
});
