import { assertEquals } from "jsr:@std/assert@1";
import { handle, normTime, type Deps, type Punch } from "./handler.ts";

function fake(over: Partial<Deps> = {}) {
  const punches: Punch[] = []; const users: unknown[] = []; const touched: string[] = [];
  const deps: Deps = {
    deviceToken: "tok", deviceSn: undefined,
    savePunches: async (r) => { punches.push(...r); },
    saveUsers: async (r) => { users.push(...r); },
    touch: async (sn) => { touched.push(sn); },
    usersSyncedAt: async () => 0,
    now: () => 1_800_000_000_000,
    ...over,
  };
  return { deps, punches, users, touched };
}

Deno.test("normTime", () => {
  assertEquals(normTime("2026-12-19 9:04"), "2026-12-19T09:04:00");
  assertEquals(normTime("2026/1/2 09:04:05"), "2026-01-02T09:04:05");
  assertEquals(normTime("bad"), null);
});

Deno.test("agent needs the token", async () => {
  const f = fake();
  const r = await handle(new Request("http://x/functions/v1/hr-device/punches", { method: "POST", body: "{}" }), f.deps);
  assertEquals(r.status, 401);
});

Deno.test("agent saves punches and users per device", async () => {
  const f = fake();
  const body = { device_sn: "AAA", punches: [{ user_id: 2, time: "2026-12-19 09:04:00" }, { user_id: "", time: "x" }], users: [{ pin: 2, name: "Ahmed" }] };
  const r = await handle(new Request("http://x/hr-device/punches", { method: "POST", headers: { "X-Device-Token": "tok" }, body: JSON.stringify(body) }), f.deps);
  assertEquals(r.status, 200);
  assertEquals(f.punches, [{ device_sn: "AAA", device_user_id: "2", punched_at: "2026-12-19T09:04:00", source: "device" }]);
  assertEquals(f.users, [{ device_sn: "AAA", pin: "2", name: "Ahmed" }]);
  assertEquals(f.touched, ["AAA"]);
});

Deno.test("ADMS attendance and users", async () => {
  const f = fake();
  let r = await handle(new Request("http://x/hr-device/iclock/cdata?SN=K50&table=ATTLOG", { method: "POST", body: "2\t2026-12-20 09:01:00\t0\t1\n" }), f.deps);
  assertEquals(await r.text(), "OK: 1");
  r = await handle(new Request("http://x/hr-device/iclock/cdata?SN=K50&table=OPERLOG", { method: "POST", body: "USER PIN=2\tName=Mona\tPri=0\n" }), f.deps);
  assertEquals(await r.text(), "OK: 1");
  assertEquals(f.punches[0].device_sn, "K50");
  assertEquals(f.users, [{ device_sn: "K50", pin: "2", name: "Mona" }]);
  r = await handle(new Request("http://x/hr-device/iclock/getrequest?SN=K50"), f.deps);
  assertEquals((await r.text()).endsWith("DATA QUERY USERINFO"), true);
  r = await handle(new Request("http://x/hr-device/iclock/cdata?SN=K50&options=all"), f.deps);
  assertEquals((await r.text()).startsWith("GET OPTION FROM: K50"), true);
});

Deno.test("attendance alerts are checked when a device really connects, and never block the punches", async () => {
  let n = 0;
  const f = fake({ alerts: async () => { n++; throw new Error("down"); } });
  const post = (tok: string) => handle(new Request("http://x/hr-device/punches", { method: "POST", headers: { "X-Device-Token": tok }, body: JSON.stringify({ device_sn: "AAA", punches: [{ user_id: 2, time: "2026-12-19 09:04:00" }] }) }), f.deps);
  assertEquals((await post("wrong")).status, 401);
  assertEquals(n, 0);
  assertEquals((await post("tok")).status, 200);
  assertEquals(n, 1);
  assertEquals(f.punches.length, 1);
  await (await handle(new Request("http://x/hr-device/iclock/getrequest?SN=BBB"), f.deps)).text();
  assertEquals(n, 2);
});
