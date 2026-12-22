// Web Push بالـ WebCrypto بس (من غير مكتبات): تشفير RFC 8291 (aes128gcm) وتوقيع VAPID (RFC 8292).
// بيشتغل في Deno (السيرفر) وفي Node 20 (الاختبارات).
const enc = new TextEncoder();
const subtle = globalThis.crypto.subtle;

export const b64u = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
export const unb64u = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4)), (c) => c.charCodeAt(0));
const cat = (...a: Uint8Array[]) => { const o = new Uint8Array(a.reduce((n, x) => n + x.length, 0)); let i = 0; for (const x of a) { o.set(x, i); i += x.length; } return o; };

export interface VapidKeys { publicKey: string; privateJwk: JsonWebKey }   // publicKey = raw (65 bytes) base64url

export async function generateVapidKeys(): Promise<VapidKeys> {
  const kp = await subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]) as CryptoKeyPair;
  const raw = new Uint8Array(await subtle.exportKey("raw", kp.publicKey));
  return { publicKey: b64u(raw), privateJwk: await subtle.exportKey("jwk", kp.privateKey) };
}

// WebCrypto بياخد بايتات على ArrayBuffer عادي: نسخة بتضمن ده (TypeScript الجديد بيرفض SharedArrayBuffer)
const own = (b: Uint8Array) => new Uint8Array(b);

async function hkdf(salt: Uint8Array, ikm: Uint8Array, info: Uint8Array, len: number) {
  const k = await subtle.importKey("raw", own(ikm), "HKDF", false, ["deriveBits"]);
  return new Uint8Array(await subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt: own(salt), info: own(info) }, k, len * 8));
}

export async function vapidHeader(endpoint: string, keys: VapidKeys, subject: string, now = Date.now()) {
  const aud = new URL(endpoint).origin;
  const head = b64u(enc.encode(JSON.stringify({ typ: "JWT", alg: "ES256" })));
  const body = b64u(enc.encode(JSON.stringify({ aud, exp: Math.floor(now / 1000) + 12 * 3600, sub: subject })));
  const key = await subtle.importKey("jwk", { ...keys.privateJwk, key_ops: ["sign"] }, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const sig = new Uint8Array(await subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, enc.encode(`${head}.${body}`)));
  return `vapid t=${head}.${body}.${b64u(sig)}, k=${keys.publicKey}`;
}

// تشفير الرسالة لاشتراك واحد (p256dh و auth من المتصفح)
export async function encrypt(p256dh: string, authSecret: string, payload: Uint8Array, salt = crypto.getRandomValues(new Uint8Array(16))) {
  const uaPublic = unb64u(p256dh);
  const auth = unb64u(authSecret);
  const as = await subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]) as CryptoKeyPair;
  const asPublic = new Uint8Array(await subtle.exportKey("raw", as.publicKey));
  const ua = await subtle.importKey("raw", uaPublic, { name: "ECDH", namedCurve: "P-256" }, false, []);
  const ecdh = new Uint8Array(await subtle.deriveBits({ name: "ECDH", public: ua }, as.privateKey, 256));
  const ikm = await hkdf(auth, ecdh, cat(enc.encode("WebPush: info\0"), uaPublic, asPublic), 32);
  const cek = await hkdf(salt, ikm, enc.encode("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hkdf(salt, ikm, enc.encode("Content-Encoding: nonce\0"), 12);
  const key = await subtle.importKey("raw", cek, "AES-GCM", false, ["encrypt"]);
  const ct = new Uint8Array(await subtle.encrypt({ name: "AES-GCM", iv: nonce }, key, cat(payload, new Uint8Array([2]))));
  const rs = new Uint8Array([0, 0, 16, 0]);   // 4096
  return cat(salt, rs, new Uint8Array([asPublic.length]), asPublic, ct);
}

export interface Subscription { endpoint: string; p256dh: string; auth: string }

// بيرجع status الرد: 201 تمام، 404/410 الاشتراك مات
export async function sendPush(sub: Subscription, data: unknown, keys: VapidKeys, subject: string, fetchFn: typeof fetch = fetch) {
  const body = await encrypt(sub.p256dh, sub.auth, enc.encode(JSON.stringify(data)));
  const res = await fetchFn(sub.endpoint, {
    method: "POST",
    headers: {
      Authorization: await vapidHeader(sub.endpoint, keys, subject),
      "Content-Encoding": "aes128gcm", "Content-Type": "application/octet-stream", TTL: "86400", Urgency: "high",
    },
    body,
  });
  return res.status;
}
