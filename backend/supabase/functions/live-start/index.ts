// live-start — sends Live Activity push-to-starts for windows that just
// opened (2026-11-28). Called every minute by pg_cron's
// `kick_live_activity_starts()`, and only when somebody is due.
//
// It claims rows for every user in the project, so only two callers get in:
// the job, with the token the database made for itself (2026-11-29 — no
// service role key copied anywhere), or a person holding the service role
// key. `authorizeLiveStart` is that check; verify_jwt is off in config.toml.

import { bearerToken, isServiceRoleToken } from "../_shared/auth.ts";
import { serviceClient, SUPABASE_SERVICE_ROLE_KEY_ENV } from "../_shared/db.ts";
import {
  errorResponse,
  handleOptions,
  json,
  requireMethod,
} from "../_shared/http.ts";
import { readEnv } from "../_shared/util.ts";
import { authorizeLiveStart, runLiveStart } from "./handlers.ts";

Deno.serve(async (req: Request): Promise<Response> => {
  const preflight = handleOptions(req);
  if (preflight) return preflight;
  try {
    requireMethod(req, ["POST"]);
    const admin = serviceClient();
    await authorizeLiveStart(req.headers, admin,
                             readEnv(SUPABASE_SERVICE_ROLE_KEY_ENV),
                             isServiceRoleToken, bearerToken);
    return json(await runLiveStart(admin));
  } catch (err) {
    return errorResponse(err);
  }
});
