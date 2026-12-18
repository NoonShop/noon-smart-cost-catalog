// deno test supabase/functions/manage-user/handler_test.ts
import { deepStrictEqual as assertEquals, ok } from "node:assert";
import { type Deps, handle } from "./handler.ts";

function deps(over: Partial<Deps> = {}) {
  const calls: string[] = [];
  const d: Deps = {
    getUser: async (h) => (h === "Bearer admin" ? { id: "a1" } : h === "Bearer editor" ? { id: "e1" } : null),
    getProfile: async (id) => (id === "a1" ? { role: "admin", active: true } : { role: "editor", active: true }),
    getTarget: async (id) => ({ u1: { id: "u1", email: "ali@x.com", active: true, full_name: "Ali" },
      u2: { id: "u2", email: "aly@gmial.com", active: false, full_name: "Ali 2" },
      a1: { id: "a1", email: "me@x.com", active: true, full_name: "Me" } } as Record<string, any>)[id] ?? null,
    emailTaken: async (e) => e === "taken@x.com",
    setPassword: async (id) => { calls.push(`pw:${id}`); },
    setEmail: async (id, e) => { calls.push(`email:${id}:${e}`); },
    setName: async (id, n) => { calls.push(`name:${id}:${n}`); },
    remove: async (id) => { calls.push(`rm:${id}`); },
    log: async (r) => { calls.push(`log:${r.userId}`); },
    ...over,
  };
  return { d, calls };
}
const post = (auth: string | null, body: unknown) =>
  new Request("http://x/manage-user", { method: "POST", headers: { ...(auth ? { Authorization: auth } : {}) }, body: JSON.stringify(body) });

Deno.test("only an admin", async () => {
  const { d } = deps();
  assertEquals((await handle(post("Bearer editor", { action: "delete", user_id: "u2" }), d)).status, 403);
  assertEquals((await handle(post(null, { action: "delete", user_id: "u2" }), d)).status, 401);
});
Deno.test("new password: at least 8, written to the log", async () => {
  const { d, calls } = deps();
  assertEquals((await handle(post("Bearer admin", { action: "set_password", user_id: "u1", password: "short" }), d)).status, 400);
  const r = await handle(post("Bearer admin", { action: "set_password", user_id: "u1", password: "Noon2026!x" }), d);
  assertEquals(r.status, 200); assertEquals(calls, ["pw:u1", "log:u1"]);
});
Deno.test("edit name and email; a taken email refused", async () => {
  const { d, calls } = deps();
  assertEquals((await handle(post("Bearer admin", { action: "edit", user_id: "u1", email: "taken@x.com" }), d)).status, 409);
  const r = await handle(post("Bearer admin", { action: "edit", user_id: "u1", email: " Ali.Z@X.com ", full_name: "Ali Zenary" }), d);
  assertEquals(r.status, 200); assertEquals(calls, ["email:u1:ali.z@x.com", "name:u1:Ali Zenary", "log:u1"]);
});
Deno.test("delete: only a switched-off account, never yourself; work under it → kept", async () => {
  const { d, calls } = deps();
  assertEquals((await handle(post("Bearer admin", { action: "delete", user_id: "u1" }), d)).status, 400);
  assertEquals((await handle(post("Bearer admin", { action: "delete", user_id: "a1" }), d)).status, 400);
  assertEquals((await handle(post("Bearer admin", { action: "delete", user_id: "u2" }), d)).status, 200);
  ok(calls.includes("rm:u2"));
  const { d: d2 } = deps({ remove: async () => { throw new Error("update or delete on table violates foreign key constraint"); } });
  assertEquals((await handle(post("Bearer admin", { action: "delete", user_id: "u2" }), d2)).status, 409);
});
