import { assertEquals } from "jsr:@std/assert@1";
import { type Deps, handle } from "./handler.ts";

const ID = "00000000-0000-0000-0000-000000005a01";
const get = (q: string, auth = "Bearer user") =>
  new Request(`http://x/monitor-shot?${q}`, { headers: auth ? { Authorization: auth } : {} });

function deps(over: Partial<Deps> = {}) {
  const calls: { open: [string, string, boolean][]; download: string[] } = { open: [], download: [] };
  const d: Deps = {
    open(a, id, full) {
      calls.open.push([a, id, full]);
      return Promise.resolve({ path: "dev/2026/1.webp", error: null });
    },
    download(p) {
      calls.download.push(p);
      return Promise.resolve(new Uint8Array([82, 73, 70, 70]));
    },
    ...over,
  };
  return { d, calls };
}

Deno.test("streams the picture after the database allowed it", async () => {
  const { d, calls } = deps();
  const r = await handle(get(`id=${ID}&full=1`), d);
  assertEquals(r.status, 200);
  assertEquals(r.headers.get("Content-Type"), "image/webp");
  assertEquals(r.headers.get("Cache-Control"), "private, max-age=3600");
  assertEquals(new Uint8Array(await r.arrayBuffer()), new Uint8Array([82, 73, 70, 70]));
  assertEquals(calls.open, [["Bearer user", ID, true]]);
  assertEquals(calls.download, ["dev/2026/1.webp"]);
});

Deno.test("thumbnail: full is false", async () => {
  const { d, calls } = deps();
  await (await handle(get(`id=${ID}`), d)).arrayBuffer();
  assertEquals(calls.open[0][2], false);
});

Deno.test("no token, bad id, wrong method", async () => {
  const { d, calls } = deps();
  assertEquals((await handle(get(`id=${ID}`, ""), d)).status, 401);
  assertEquals((await handle(get("id=../../etc"), d)).status, 400);
  assertEquals((await handle(new Request(`http://x/?id=${ID}`, { method: "POST", headers: { Authorization: "Bearer u" } }), d)).status, 405);
  assertEquals((await handle(new Request("http://x/", { method: "OPTIONS" }), d)).status, 200);
  assertEquals(calls.open.length, 0);
});

Deno.test("the database says no: nothing is downloaded", async () => {
  for (const [code, status] of [["42501", 403], ["P0002", 404], ["PGRST301", 401], ["XX000", 500]] as const) {
    const { d, calls } = deps({ open: () => Promise.resolve({ path: null, error: { code, message: "لا" } }) });
    const r = await handle(get(`id=${ID}`), d);
    assertEquals(r.status, status);
    assertEquals(calls.download.length, 0);
    const body = await r.json();
    assertEquals(body.ok, false);
    if (status === 500) assertEquals(body.message, "حصلت مشكلة، جرّب تاني");
  }
});

Deno.test("file missing from storage", async () => {
  const { d } = deps({ download: () => Promise.resolve(null) });
  assertEquals((await handle(get(`id=${ID}`), d)).status, 404);
});
