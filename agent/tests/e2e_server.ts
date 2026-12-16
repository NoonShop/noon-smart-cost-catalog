// Local stand-in for the deployed «agent» Edge Function: the real handler.ts, with the database calls going straight
// to a test Postgres (as service_role, like PostgREST would) and screenshots kept in memory. Used by agent/tests/e2e.sh.
import pg from "npm:pg@8";
import { handle } from "../../supabase/functions/agent/handler.ts";

const client = new pg.Client({ connectionString: Deno.env.get("E2E_DATABASE_URL") });
await client.connect();
const ARGS: Record<string, string[]> = {
  agent_enroll: ["p_code", "p_public_key", "p_info"],
  agent_key: ["p_device"],
  agent_heartbeat: ["p_device", "p_nonce", "p_ts", "p_ip", "p_body"],
  agent_config: ["p_device", "p_nonce", "p_ts"],
  agent_update: ["p_device", "p_nonce", "p_ts"],
  agent_ingest: ["p_device", "p_nonce", "p_ts", "p_batch", "p_body"],
  agent_screenshot: ["p_device", "p_nonce", "p_ts", "p_meta"],
  agent_screenshot_stored: ["p_device", "p_id"],
};
let queue: Promise<unknown> = Promise.resolve();

Deno.serve({ port: Number(Deno.env.get("E2E_PORT") ?? "8787"), onListen: () => console.log("e2e server ready") }, (req) =>
  handle(req, {
    rpc(fn, args) {
      const names = ARGS[fn];
      const params = names.map((n) => (typeof args[n] === "object" && args[n] !== null ? JSON.stringify(args[n]) : args[n] ?? null));
      const sql = `select public.${fn}(${names.map((n, i) => `${n} => $${i + 1}`).join(", ")}) as r`;
      // one at a time, each in its own transaction with the service_role claim (as PostgREST does)
      const run = queue.then(async () => {
        await client.query("begin");
        try {
          await client.query("select set_config('request.jwt.claim.role', 'service_role', true)");
          const res = await client.query(sql, params);
          await client.query("commit");
          return { data: res.rows[0].r, error: null };
        } catch (e) {
          await client.query("rollback");
          const err = e as { code?: string; message: string };
          return { data: null, error: { code: err.code, message: err.message } };
        }
      });
      queue = run;
      return run;
    },
    upload(path, bytes) {
      console.log(`stored ${path} (${bytes.length} bytes)`);
      return Promise.resolve();
    },
    remove(paths) {
      console.log(`retention removed ${paths.length} file(s)`);
      return Promise.resolve();
    },
    fetchRelease: () => Promise.resolve(new Response("no releases in e2e", { status: 404 })),
  })
);
