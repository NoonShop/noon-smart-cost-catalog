// deno test supabase/functions/sync-odoo/handler_test.ts
import { deepStrictEqual as assertEquals } from "node:assert";
import { type Deps, handle } from "./handler.ts";

function deps(over: Partial<Deps> = {}) {
  const calls = { dispatched: 0, records: [] as unknown[] };
  const d: Deps = {
    getUser: async (h) => (h === "Bearer good" ? { id: "u1", email: "a@b.com" } : null),
    getProfile: async () => ({ role: "editor", active: true, full_name: "Osama", permissions: ["sync_catalog", "sync_product"] }),
    runningRun: async () => null,
    findProduct: async (sku) => {
      const all: Record<string, { sku: string; barcode: string | null; cost_locked: boolean }> = {
        N1: { sku: "N1", barcode: "628", cost_locked: false },
        N2: { sku: "N2", barcode: null, cost_locked: false },
        N3: { sku: "N3", barcode: "629", cost_locked: true },
      };
      return all[sku.toUpperCase()] ?? null;
    },
    recentDispatch: async () => null,
    dispatch: async () => { calls.dispatched++; },
    record: async (r) => { calls.records.push(r); },
    ...over,
  };
  return { d, calls };
}
const post = (auth?: string, body?: unknown) =>
  new Request("http://x/sync-odoo", {
    method: "POST",
    headers: { ...(auth ? { Authorization: auth } : {}), ...(body ? { "Content-Type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });

Deno.test("editor starts a sync and it is recorded", async () => {
  const { d, calls } = deps();
  const res = await handle(post("Bearer good"), d);
  assertEquals(res.status, 202);
  assertEquals(calls.dispatched, 1);
  assertEquals((calls.records[0] as { status: string }).status, "dispatched");
});

Deno.test("not signed in → 401, nothing dispatched", async () => {
  const { d, calls } = deps();
  assertEquals((await handle(post(), d)).status, 401);
  assertEquals((await handle(post("Bearer bad"), d)).status, 401);
  assertEquals(calls.dispatched, 0);
});

Deno.test("viewer or inactive user → 403 and rejection recorded", async () => {
  for (const profile of [{ role: "viewer" as const, active: true }, { role: "admin" as const, active: false }, null]) {
    const { d, calls } = deps({ getProfile: async () => profile });
    assertEquals((await handle(post("Bearer good"), d)).status, 403);
    assertEquals(calls.dispatched, 0);
    assertEquals((calls.records[0] as { status: string }).status, "rejected");
  }
});

Deno.test("refuses while a refresh is running or was just requested", async () => {
  let r = deps({ runningRun: async () => ({ id: 7, started_at: "now" }) });
  assertEquals((await handle(post("Bearer good"), r.d)).status, 409);
  assertEquals(r.calls.dispatched, 0);
  r = deps({ recentDispatch: async () => ({ id: 1, requested_at: "now" }) });
  assertEquals((await handle(post("Bearer good"), r.d)).status, 409);
  assertEquals(r.calls.dispatched, 0);
});

Deno.test("GitHub failure → 502 with reason, recorded as failed", async () => {
  const { d, calls } = deps({ dispatch: async () => { throw new Error("GitHub رد بـ 401"); } });
  const res = await handle(post("Bearer good"), d);
  assertEquals(res.status, 502);
  assertEquals((await res.json()).message.includes("401"), true);
  assertEquals((calls.records[0] as { status: string }).status, "failed");
});

Deno.test("CORS preflight and wrong method", async () => {
  const { d } = deps();
  assertEquals((await handle(new Request("http://x", { method: "OPTIONS" }), d)).status, 200);
  assertEquals((await handle(new Request("http://x", { method: "GET" }), d)).status, 405);
});

Deno.test("single product: dispatched with its SKU recorded", async () => {
  const { d, calls } = deps();
  const res = await handle(post("Bearer good", { sku: "n1" }), d);
  assertEquals(res.status, 202);
  assertEquals(calls.dispatched, 1);
  assertEquals((calls.records[0] as { target_sku: string }).target_sku, "N1");
  assertEquals((await res.json()).message.includes("N1"), true);
});

Deno.test("single product: unknown, no barcode, or locked manual cost → refused, nothing dispatched", async () => {
  for (const [sku, status] of [["X9", 404], ["N2", 400], ["N3", 409]] as const) {
    const { d, calls } = deps();
    assertEquals((await handle(post("Bearer good", { sku }), d)).status, status);
    assertEquals(calls.dispatched, 0);
  }
});

Deno.test("whole catalog when no SKU is sent", async () => {
  const { d, calls } = deps();
  assertEquals((await handle(post("Bearer good", {}), d)).status, 202);
  assertEquals((calls.records[0] as { target_sku: string | null }).target_sku, null);
});

Deno.test("editor without the sync permission is refused (catalog and product separately)", async () => {
  const { d, calls } = deps({ getProfile: async () => ({ role: "editor", active: true, permissions: ["sync_product"] }) });
  const r1 = await handle(post("Bearer good"), d);
  assertEquals(r1.status, 403);
  assertEquals(calls.dispatched, 0);
  const r2 = await handle(post("Bearer good", { sku: "N1" }), d);
  assertEquals(r2.status, 202);
  assertEquals(calls.dispatched, 1);
  const only = deps({ getProfile: async () => ({ role: "editor", active: true, permissions: [] }) });
  assertEquals((await handle(post("Bearer good", { sku: "N1" }), only.d)).status, 403);
});

Deno.test("admin needs no listed permissions", async () => {
  const { d, calls } = deps({ getProfile: async () => ({ role: "admin", active: true, permissions: [] }) });
  assertEquals((await handle(post("Bearer good"), d)).status, 202);
  assertEquals(calls.dispatched, 1);
});
