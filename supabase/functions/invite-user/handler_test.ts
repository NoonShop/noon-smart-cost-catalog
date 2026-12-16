// deno test supabase/functions/invite-user/handler_test.ts
import { deepStrictEqual as assertEquals, ok } from "node:assert";
import { type Deps, handle, isEmailDeliveryError } from "./handler.ts";

function deps(over: Partial<Deps> = {}) {
  const calls = { invites: [] as string[], links: [] as string[], grants: [] as Parameters<Deps["grant"]>[0][] };
  const d: Deps = {
    getUser: async (h) => (h === "Bearer admin" ? { id: "a1" } : h === "Bearer editor" ? { id: "e1" } : null),
    getProfile: async (id) => (id === "a1" ? { role: "admin", active: true } : { role: "editor", active: true }),
    findAccount: async (email) =>
      email === "old@x.com" ? { id: "u-old", accepted: true } : email === "pending@x.com" ? { id: "u-p", accepted: false } : null,
    invite: async (email) => { calls.invites.push(email); return `u-${email}`; },
    inviteLink: async (email) => { calls.links.push(email); return { userId: `u-${email}`, link: "https://x/verify?token=t" }; },
    grant: async (row) => { calls.grants.push(row); },
    ...over,
  };
  return { d, calls };
}
const post = (auth: string | null, body: unknown) =>
  new Request("http://x/invite-user", {
    method: "POST",
    headers: { ...(auth ? { Authorization: auth } : {}), "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });

Deno.test("admin invites an editor with chosen permissions", async () => {
  const { d, calls } = deps();
  const res = await handle(post("Bearer admin", {
    email: " New@X.com ", role: "editor", permissions: ["noon_price", "import", "import"], full_name: "Ali",
  }), d);
  assertEquals(res.status, 201);
  const body = await res.json();
  assertEquals(body.emailed, true);
  assertEquals(calls.invites, ["new@x.com"]);
  assertEquals(calls.grants[0].permissions, ["import", "noon_price"]);
  assertEquals(calls.grants[0].role, "editor");
  assertEquals(calls.grants[0].action, "invited");
  assertEquals(calls.grants[0].invitedBy, "a1");
});

Deno.test("only an active admin can invite", async () => {
  const { d, calls } = deps();
  assertEquals((await handle(post("Bearer editor", { email: "a@x.com", role: "viewer" }), d)).status, 403);
  assertEquals((await handle(post(null, { email: "a@x.com", role: "viewer" }), d)).status, 401);
  assertEquals(calls.invites.length, 0);
});

Deno.test("validation: email, role, editor needs a permission, unknown permission", async () => {
  const { d } = deps();
  assertEquals((await handle(post("Bearer admin", { email: "bad", role: "viewer" }), d)).status, 400);
  assertEquals((await handle(post("Bearer admin", { email: "a@x.com", role: "owner" }), d)).status, 400);
  assertEquals((await handle(post("Bearer admin", { email: "a@x.com", role: "editor", permissions: [] }), d)).status, 400);
  const r = await handle(post("Bearer admin", { email: "a@x.com", role: "editor", permissions: ["drop_db"] }), d);
  assertEquals(r.status, 400);
  ok((await r.json()).message.includes("drop_db"));
});

Deno.test("admin gets all permissions, viewer none", async () => {
  const { d, calls } = deps();
  await handle(post("Bearer admin", { email: "boss@x.com", role: "admin" }), d);
  await handle(post("Bearer admin", { email: "v@x.com", role: "viewer", permissions: ["import"] }), d);
  assertEquals(calls.grants[0].permissions.length, 15);
  assertEquals(calls.grants[1].permissions, []);
});

Deno.test("existing account is not invited again; pending invitation is re-sent", async () => {
  const { d, calls } = deps();
  const r1 = await handle(post("Bearer admin", { email: "old@x.com", role: "viewer" }), d);
  assertEquals(r1.status, 409);
  const r2 = await handle(post("Bearer admin", { email: "pending@x.com", role: "viewer" }), d);
  assertEquals(r2.status, 201);
  assertEquals(calls.grants[0].action, "re_invited");
});

Deno.test("email not delivered → invitation link returned for the admin to send", async () => {
  const { d, calls } = deps({ invite: async () => { throw new Error("Email address not authorized"); } });
  const res = await handle(post("Bearer admin", { email: "far@x.com", role: "viewer" }), d);
  assertEquals(res.status, 201);
  const body = await res.json();
  assertEquals(body.emailed, false);
  assertEquals(body.link, "https://x/verify?token=t");
  assertEquals(calls.grants.length, 1);
});

Deno.test("other invite errors are reported, nothing granted", async () => {
  const { d, calls } = deps({ invite: async () => { throw new Error("Database error saving new user"); } });
  const res = await handle(post("Bearer admin", { email: "z@x.com", role: "viewer" }), d);
  assertEquals(res.status, 502);
  assertEquals(calls.grants.length, 0);
  assertEquals(calls.links.length, 0);
});

Deno.test("delivery error detection", () => {
  ok(isEmailDeliveryError("Email address not authorized"));
  ok(isEmailDeliveryError("Error sending invite email"));
  ok(isEmailDeliveryError("email rate limit exceeded"));
  ok(!isEmailDeliveryError("Unable to validate email address: invalid format"));
});
