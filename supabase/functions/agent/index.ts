// Supabase Edge Function: agent («رقيب» — the Windows monitoring agent's API). See handler.ts.
// Uses only the keys Supabase gives every function (SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY) and, for releases kept
// as GitHub release assets, the GITHUB_TOKEN the functions container already has. The agent sends no JWT
// (FUNCTIONS_VERIFY_JWT=false on our server): it signs every request with its own device key instead.
import { createClient } from "npm:@supabase/supabase-js@2";
import { handle } from "./handler.ts";

const BUCKET = "monitor-shots";
const url = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const githubToken = Deno.env.get("GITHUB_TOKEN") ?? "";
const db = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });

let bucketReady = false;
async function ensureBucket() {
  if (bucketReady) return;
  const { error } = await db.storage.getBucket(BUCKET);
  if (error) {
    const c = await db.storage.createBucket(BUCKET, { public: false, fileSizeLimit: 5_000_000, allowedMimeTypes: ["image/webp"] });
    if (c.error && !/already exists/i.test(c.error.message)) throw new Error(c.error.message);
  }
  bucketReady = true;
}

Deno.serve((req) =>
  handle(req, {
    async rpc(fn, args) {
      const { data, error } = await db.rpc(fn, args);
      return { data, error: error ? { code: error.code, message: error.message } : null };
    },
    async upload(path, bytes) {
      await ensureBucket();
      const { error } = await db.storage.from(BUCKET).upload(path, bytes, { contentType: "image/webp", upsert: true });
      if (error) throw new Error(error.message);
    },
    async remove(paths) {
      const { error } = await db.storage.from(BUCKET).remove(paths);
      if (error) throw new Error(error.message);
    },
    fetchRelease(releaseUrl) {
      const u = new URL(releaseUrl);
      const headers: Record<string, string> = {};
      if (u.hostname === "api.github.com") {
        headers.Accept = "application/octet-stream";
        if (githubToken) headers.Authorization = `Bearer ${githubToken}`;
      }
      return fetch(releaseUrl, { headers, redirect: "follow" });
    },
  })
);
