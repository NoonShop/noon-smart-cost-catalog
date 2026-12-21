import { assertEquals } from "jsr:@std/assert@1";
import { handle, internalEmail, type Deps } from "./handler.ts";

function fake(over: Partial<Deps> = {}) {
  const calls: string[] = [];
  const deps: Deps = {
    getUser: async (h) => (h ? { id: "hr" } : null),
    isHrManager: async () => true,
    roleOf: async () => "viewer",
    getEmployee: async () => ({ id: "e1", code: "1024", full_name: "محمد", email: null, profile_id: null }),
    emailTaken: async () => false,
    createLogin: async (email) => { calls.push(`create ${email}`); return "u1"; },
    setPassword: async (id) => { calls.push(`pw ${id}`); },
    activate: async (id) => { calls.push(`activate ${id}`); },
    link: async (e, u) => { calls.push(`link ${e} ${u}`); },
    log: async () => {},
    ...over,
  };
  return { deps, calls };
}
const post = (body: unknown, auth = "Bearer x") =>
  new Request("http://x/hr-user", { method: "POST", headers: { Authorization: auth }, body: JSON.stringify(body) });

Deno.test("internal email from code", () => assertEquals(internalEmail("A-12"), "a12@staff.hr.local"));

Deno.test("only HR", async () => {
  const f = fake({ isHrManager: async () => false });
  assertEquals((await handle(post({ employee_id: "e1", password: "123456" }), f.deps)).status, 403);
});

Deno.test("creates, activates and links a login", async () => {
  const f = fake();
  const r = await handle(post({ employee_id: "e1", password: "123456" }), f.deps);
  assertEquals(r.status, 200);
  assertEquals(f.calls, ["create 1024@staff.hr.local", "activate u1", "link e1 u1"]);
});

Deno.test("existing login: new password only", async () => {
  const f = fake({ getEmployee: async () => ({ id: "e1", code: "1", full_name: "x", email: null, profile_id: "p9" }) });
  await handle(post({ employee_id: "e1", password: "123456" }), f.deps);
  assertEquals(f.calls, ["pw p9"]);
});

Deno.test("email already has an account", async () => {
  const f = fake({ emailTaken: async () => true });
  assertEquals((await handle(post({ employee_id: "e1", password: "123456" }), f.deps)).status, 409);
});

Deno.test("no code and no e-mail: asks for the code", async () => {
  const f = fake({ getEmployee: async () => ({ id: "e1", code: null, full_name: "x", email: null, profile_id: null }) });
  assertEquals((await handle(post({ employee_id: "e1", password: "123456" }), f.deps)).status, 400);
  assertEquals(f.calls, []);
});

Deno.test("an editor's password: admin only", async () => {
  const emp = { id: "e1", code: "1", full_name: "x", email: null, profile_id: "p9" };
  const hr = fake({ getEmployee: async () => emp, roleOf: async (id) => (id === "p9" ? "editor" : "editor") });
  assertEquals((await handle(post({ employee_id: "e1", password: "123456" }), hr.deps)).status, 403);
  assertEquals(hr.calls, []);
  const admin = fake({ getEmployee: async () => emp, roleOf: async (id) => (id === "p9" ? "editor" : "admin") });
  assertEquals((await handle(post({ employee_id: "e1", password: "123456" }), admin.deps)).status, 200);
  assertEquals(admin.calls, ["pw p9"]);
});
