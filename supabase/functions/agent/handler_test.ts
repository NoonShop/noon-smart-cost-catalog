// deno test supabase/functions/agent/handler_test.ts
import { deepStrictEqual as assertEquals, ok } from "node:assert";
import { type Deps, handle, routeOf, sha256hex, signedText, statusFor } from "./handler.ts";

const DEVICE = "11111111-2222-4333-8444-555555555555";
const keys = await crypto.subtle.generateKey({ name: "Ed25519" }, true, ["sign", "verify"]) as CryptoKeyPair;
const pub = new Uint8Array(await crypto.subtle.exportKey("raw", keys.publicKey));
const pubB64 = btoa(String.fromCharCode(...pub));
const WEBP = new Uint8Array([0x52, 0x49, 0x46, 0x46, 4, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 1, 2, 3, 4]);

function deps(over: Partial<Deps> = {}) {
  const calls = { rpc: [] as [string, Record<string, unknown>][], uploads: [] as string[], removed: [] as string[] };
  const d: Deps = {
    rpc: async (fn, args) => {
      calls.rpc.push([fn, args]);
      if (fn === "agent_key") return { data: args.p_device === DEVICE ? pubB64 : null, error: null };
      if (fn === "agent_enroll") return { data: { device_id: DEVICE, config: { version: "v1" } }, error: null };
      if (fn === "agent_screenshot") return { data: { path: `${DEVICE}/2026/12/16/x.webp`, stored: false }, error: null };
      if (fn === "agent_update") return { data: { version: "1.1.0", url: "https://example.test/r.msi", sha256: "ab".repeat(32) }, error: null };
      return { data: { fn }, error: null };
    },
    upload: async (path) => { calls.uploads.push(path); },
    remove: async (paths) => { calls.removed.push(...paths); },
    fetchRelease: async () => new Response(new Uint8Array([1, 2, 3]), { headers: { "content-length": "3" } }),
    ...over,
  };
  return { d, calls };
}

async function signed(route: string, body: Uint8Array<ArrayBuffer> | string, opt: { meta?: string; device?: string; time?: number; key?: CryptoKey } = {}) {
  const bytes = typeof body === "string" ? new TextEncoder().encode(body) : body;
  const time = String(opt.time ?? Date.now());
  const nonce = crypto.randomUUID();
  const sig = new Uint8Array(await crypto.subtle.sign("Ed25519", opt.key ?? keys.privateKey,
    signedText(route, time, nonce, await sha256hex(bytes), opt.meta ?? "")));
  const headers: Record<string, string> = {
    "X-Raqeeb-Device": opt.device ?? DEVICE, "X-Raqeeb-Time": time, "X-Raqeeb-Nonce": nonce,
    "X-Raqeeb-Signature": btoa(String.fromCharCode(...sig)),
  };
  if (opt.meta !== undefined) headers["X-Raqeeb-Meta"] = opt.meta;
  return new Request(`http://x/agent/${route}`, { method: "POST", headers, body: bytes });
}

Deno.test("routes", () => {
  assertEquals(routeOf("http://x/agent/heartbeat"), "heartbeat");
  assertEquals(routeOf("http://x/functions/v1/agent/ingest"), "ingest");
  assertEquals(routeOf("http://x/agent/heartbeat/extra"), null);
  assertEquals(routeOf("http://x/agent/drop"), null);
});

Deno.test("enroll: signed with the new key, passes code and info to the database", async () => {
  const { d, calls } = deps();
  const body = JSON.stringify({ code: "ABCDE-FGHJK", public_key: pubB64, info: { hostname: "PC-1" } });
  const res = await handle(await signed("enroll", body), d);
  assertEquals(res.status, 201);
  assertEquals((await res.json()).device_id, DEVICE);
  assertEquals(calls.rpc[0][0], "agent_enroll");
  assertEquals(calls.rpc[0][1].p_info, { hostname: "PC-1" });
});

Deno.test("enroll: a signature by another key is refused", async () => {
  const other = await crypto.subtle.generateKey({ name: "Ed25519" }, true, ["sign", "verify"]) as CryptoKeyPair;
  const { d, calls } = deps();
  const body = JSON.stringify({ code: "ABCDE-FGHJK", public_key: pubB64 });
  assertEquals((await handle(await signed("enroll", body, { key: other.privateKey }), d)).status, 401);
  assertEquals(calls.rpc.length, 0);
});

Deno.test("heartbeat: good signature → rpc with device, nonce, time, ip", async () => {
  const { d, calls } = deps();
  const req = await signed("heartbeat", JSON.stringify({ agent_version: "1.0.0" }));
  const res = await handle(new Request(req, { headers: new Headers([...req.headers, ["x-forwarded-for", "41.1.1.1, 10.0.0.1"]]) }), d);
  assertEquals(res.status, 200);
  const [fn, args] = calls.rpc[1];
  assertEquals(fn, "agent_heartbeat");
  assertEquals(args.p_device, DEVICE);
  assertEquals(args.p_ip, "41.1.1.1");
  assertEquals(args.p_body, { agent_version: "1.0.0" });
});

Deno.test("heartbeat: retention paths are deleted, confirmed and never sent to the PC", async () => {
  let seen: [string, Record<string, unknown>][] = [];
  const purging = (over: Partial<Deps> = {}) => deps({
    rpc: async (fn, args) => {
      seen.push([fn, args]);
      if (fn === "agent_key") return { data: pubB64, error: null };
      if (fn === "agent_heartbeat") return { data: { server_time: 1, commands: [], purge: ["a/1.webp", "a/2.webp"] }, error: null };
      return { data: 2, error: null };
    },
    ...over,
  });
  const { d, calls } = purging();
  const res = await handle(await signed("heartbeat", "{}"), d);
  assertEquals(res.status, 200);
  const out = await res.json();
  assertEquals(out.data, { server_time: 1, commands: [] });
  assertEquals(calls.removed, ["a/1.webp", "a/2.webp"]);
  assertEquals(seen.at(-1), ["agent_purge_done", { p_paths: ["a/1.webp", "a/2.webp"] }]);

  // storage down: the heartbeat still answers, nothing is confirmed
  seen = [];
  const { d: d2 } = purging({ remove: async () => { throw new Error("down"); } });
  const res2 = await handle(await signed("heartbeat", "{}"), d2);
  assertEquals(res2.status, 200);
  ok(!seen.some(([fn]) => fn === "agent_purge_done"));
});

Deno.test("a changed body, an unknown device or missing headers are refused", async () => {
  const { d } = deps();
  const req = await signed("heartbeat", JSON.stringify({ a: 1 }));
  const tampered = new Request(req.url, { method: "POST", headers: req.headers, body: JSON.stringify({ a: 2 }) });
  assertEquals((await handle(tampered, d)).status, 401);
  assertEquals((await handle(await signed("heartbeat", "{}", { device: "99999999-2222-4333-8444-555555555555" }), d)).status, 401);
  assertEquals((await handle(new Request("http://x/agent/heartbeat", { method: "POST", body: "{}" }), d)).status, 401);
  assertEquals((await handle(new Request("http://x/agent/heartbeat"), d)).status, 405);
});

Deno.test("a signature for one route can't be used on another", async () => {
  const { d } = deps();
  const req = await signed("config", "{}");
  const moved = new Request("http://x/agent/update", { method: "POST", headers: req.headers, body: "{}" });
  assertEquals((await handle(moved, d)).status, 401);
});

Deno.test("ingest needs a batch id", async () => {
  const { d, calls } = deps();
  assertEquals((await handle(await signed("ingest", JSON.stringify({ minutes: [] })), d)).status, 400);
  const b = crypto.randomUUID();
  assertEquals((await handle(await signed("ingest", JSON.stringify({ batch_id: b, minutes: [{ t: "x" }] })), d)).status, 200);
  const last = calls.rpc.at(-1)!;
  assertEquals(last[0], "agent_ingest");
  assertEquals(last[1].p_batch, b);
  assertEquals(last[1].p_body, { minutes: [{ t: "x" }], events: [] });
});

Deno.test("screenshot: WebP only, uploaded to the path the database gives, then marked stored", async () => {
  const { d, calls } = deps();
  const id = crypto.randomUUID();
  const meta = JSON.stringify({ id, taken_at: new Date().toISOString(), phash: "123" });
  assertEquals((await handle(await signed("screenshot", WEBP, { meta }), d)).status, 200);
  assertEquals(calls.uploads, [`${DEVICE}/2026/12/16/x.webp`]);
  assertEquals(calls.rpc.find((c) => c[0] === "agent_screenshot")![1].p_meta, { id, taken_at: JSON.parse(meta).taken_at, phash: "123", bytes: WEBP.length });
  ok(calls.rpc.some((c) => c[0] === "agent_screenshot_stored" && c[1].p_id === id));
  // the meta header is part of the signature
  const req = await signed("screenshot", WEBP, { meta });
  const h = new Headers(req.headers); h.set("X-Raqeeb-Meta", JSON.stringify({ id: crypto.randomUUID() }));
  assertEquals((await handle(new Request(req.url, { method: "POST", headers: h, body: WEBP }), d)).status, 401);
  // not WebP
  assertEquals((await handle(await signed("screenshot", new Uint8Array([1, 2, 3]), { meta }), d)).status, 400);
});

Deno.test("screenshot already stored: no second upload", async () => {
  const { d, calls } = deps({
    rpc: async (fn) => fn === "agent_key" ? { data: pubB64, error: null } : { data: { path: "p", stored: true }, error: null },
  });
  const meta = JSON.stringify({ id: crypto.randomUUID(), taken_at: new Date().toISOString() });
  assertEquals((await handle(await signed("screenshot", WEBP, { meta }), d)).status, 200);
  assertEquals(calls.uploads.length, 0);
});

Deno.test("storage down → 503 (the agent keeps the file and tries again)", async () => {
  const { d } = deps({ upload: async () => { throw new Error("down"); } });
  const meta = JSON.stringify({ id: crypto.randomUUID(), taken_at: new Date().toISOString() });
  assertEquals((await handle(await signed("screenshot", WEBP, { meta }), d)).status, 503);
});

Deno.test("download streams the release with its version and hash", async () => {
  const { d } = deps();
  const res = await handle(await signed("download", ""), d);
  assertEquals(res.status, 200);
  assertEquals(res.headers.get("x-raqeeb-version"), "1.1.0");
  assertEquals(new Uint8Array(await res.arrayBuffer()), new Uint8Array([1, 2, 3]));
});

Deno.test("database errors map to statuses the agent understands", () => {
  assertEquals(statusFor({ code: "28000", message: "" }), 401);
  assertEquals(statusFor({ code: "22008", message: "" }), 400);
  assertEquals(statusFor({ code: "23505", message: "" }), 409);
  assertEquals(statusFor({ code: "54000", message: "" }), 413);
  assertEquals(statusFor({ code: "XX000", message: "" }), 500);
});

Deno.test("Rust signature vector (agent/crates/raqeeb-core/src/protocol.rs) verifies here", async () => {
  const { b64decode, verifyEd25519 } = await import("./handler.ts");
  const text = signedText("heartbeat", "1765000000000", "11111111-2222-4333-8444-555555555555",
    await sha256hex(new TextEncoder().encode("{}")), "");
  ok(await verifyEd25519(b64decode("6kpsY+KcUgq+9VB7Ey7F+ZVHdq6+vnuSQh7qaRRG0iw=")!,
    b64decode("715oK9k2ui/t/M1Noiwyig4feBSpn1hhI17yoSMsKqrZB3SiiPFPTiDrcRSimbEXUfHVst6hhKYvZRbRgDi7DA==")!, text));
});
