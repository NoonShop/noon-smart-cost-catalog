import { assertEquals } from "jsr:@std/assert";
import { handle, type Deps } from "./handler.ts";

function fake(over: Partial<Deps> = {}) {
  const calls: string[] = [];
  const deps: Deps = {
    allowed: async (h) => h === "Bearer ok",
    keys: async () => ({ publicKey: "PUB", privateJwk: {} }),
    pending: async () => [{ id: 1, user_id: "u1", title: "t", body: "b", link: "hr/me", key: "k", n: 1 }, { id: 2, user_id: "u2", title: "t2", body: null, link: null, key: "k2", n: 1 }],
    subs: async () => [{ id: 10, user_id: "u1", endpoint: "https://a", p256dh: "x", auth: "y" }, { id: 11, user_id: "u1", endpoint: "https://gone", p256dh: "x", auth: "y" }],
    markPushed: async (ids) => { calls.push(`pushed ${ids}`); },
    dropSub: async (id) => { calls.push(`drop ${id}`); },
    okSub: async (id) => { calls.push(`ok ${id}`); },
    send: async (s) => (s.endpoint.includes("gone") ? 410 : 201),
    ...over,
  };
  return { deps, calls };
}
const post = (auth?: string) => new Request("http://x", { method: "POST", headers: auth ? { Authorization: auth } : {} });

Deno.test("GET gives the public key", async () => {
  assertEquals((await (await handle(new Request("http://x"), fake().deps)).json()).key, "PUB");
});
Deno.test("needs a signed-in user or the server", async () => {
  const f = fake();
  assertEquals((await handle(post(), f.deps)).status, 401);
  assertEquals(f.calls, []);
});
Deno.test("sends, drops dead phones, marks everything pushed once", async () => {
  const f = fake();
  const r = await (await handle(post("Bearer ok"), f.deps)).json();
  assertEquals([r.sent, r.dead, r.notifications], [1, 1, 2]);
  assertEquals(f.calls, ["ok 10", "drop 11", "pushed 1,2"]);
});
