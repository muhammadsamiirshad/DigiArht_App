// DigiArht push (FR-28): a Supabase Edge Function that turns each new row of public.notifications into a
// Firebase Cloud Messaging push (HTTP v1 API). Free: Supabase Edge Functions (500k calls/month on the free
// plan) and FCM (no charge).
//
// Called by a Database Webhook on INSERT into public.notifications (docs/PUSH_SETUP.md).
// Secrets (supabase secrets set ...):
//   FIREBASE_SERVICE_ACCOUNT  the service-account JSON from Firebase (Project settings -> Service accounts)
//   PUSH_WEBHOOK_SECRET       any long random text; the webhook sends it in the x-webhook-secret header
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase automatically.
//
// The in-app inbox already has the notification; this only adds the push to a closed phone. A push is skipped
// when the user has no token or switched that group off (screen 27). Deal updates cannot be switched off.

import { createClient } from "npm:@supabase/supabase-js@2";

type Row = { id: number; user_id: string; kind: string; data: Record<string, unknown>; created_at: string };

const TEXT: Record<string, { en: [string, string]; ur: [string, string] }> = {
  new_bid: { en: ["New bid", "{amount} per 40 kg on your corn"], ur: ["نئی بولی", "آپ کی مکئی پر {amount} فی 40 کلو"] },
  outbid: { en: ["You were outbid", "The highest bid is now {amount}"], ur: ["آپ کی بولی پیچھے رہ گئی", "اب سب سے بڑی بولی {amount} ہے"] },
  bid_accepted: { en: ["Bid accepted", "Open the deal to see contact details"], ur: ["بولی قبول", "رابطہ دیکھنے کے لیے سودا کھولیں"] },
  deal_started: { en: ["Deal started", "Open the deal to see the buyer's contact"], ur: ["سودا شروع", "خریدار کا رابطہ دیکھنے کے لیے سودا کھولیں"] },
  listing_closed: { en: ["Listing closed", "A listing you bid on is closed"], ur: ["فصل بند", "جس فصل پر آپ نے بولی لگائی وہ بند ہو گئی"] },
  deal_confirmed_by_other: { en: ["Deal confirmed", "The other side confirmed. Please confirm too."], ur: ["سودے کی تصدیق", "دوسری طرف نے تصدیق کر دی۔ آپ بھی تصدیق کریں۔"] },
  deal_completed: { en: ["Deal completed", "Both sides confirmed"], ur: ["سودا مکمل", "دونوں طرف سے تصدیق ہو گئی"] },
  penalty: { en: ["Deal reported", "Bidding is paused for your account"], ur: ["سودے کی رپورٹ", "آپ کے اکاؤنٹ کی بولی معطل ہے"] },
  listing_reopened: { en: ["Listing open again", "Your listing is open for bids again"], ur: ["فصل دوبارہ کھل گئی", "آپ کی فصل دوبارہ بولی کے لیے کھل گئی"] },
  deal_expired: { en: ["Deal time ended", "The listing is open for bids again"], ur: ["سودے کا وقت ختم", "فصل دوبارہ بولی کے لیے کھل گئی"] },
  verification_approved: { en: ["Account verified", "You can now place bids"], ur: ["اکاؤنٹ کی تصدیق ہو گئی", "اب آپ بولی لگا سکتے ہیں"] },
  verification_rejected: { en: ["Documents not approved", "Open the app to see why"], ur: ["کاغذات منظور نہیں ہوئے", "وجہ دیکھنے کے لیے ایپ کھولیں"] },
};

// the same groups as lib/features/profile/notification_settings_screen.dart
function group(kind: string): string {
  if (kind === "new_bid" || kind === "outbid") return kind;
  if (kind === "listing_closed" || kind === "listing_reopened") return "listings";
  if (kind.startsWith("verification_")) return "account";
  return "deals";
}

const rs = (v: unknown) => (typeof v === "number" ? "Rs " + v.toLocaleString("en-US") : "");

// ---------------------------------------------------------------- Google access token (RS256 JWT)
let cached: { token: string; exp: number } | null = null;

function b64url(data: ArrayBuffer | string): string {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : new Uint8Array(data);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function accessToken(sa: { client_email: string; private_key: string }): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.exp - 60 > now) return cached.token;
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${header}.${claims}`));
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${header}.${claims}.${b64url(sig)}`,
    }),
  });
  if (!res.ok) throw new Error(`google token ${res.status}: ${await res.text()}`);
  const j = await res.json();
  cached = { token: j.access_token, exp: now + (j.expires_in ?? 3600) };
  return cached.token;
}

// ---------------------------------------------------------------- handler
Deno.serve(async (req) => {
  const secret = Deno.env.get("PUSH_WEBHOOK_SECRET");
  if (!secret || req.headers.get("x-webhook-secret") !== secret) return new Response("forbidden", { status: 403 });

  let row: Row;
  try {
    const body = await req.json();
    if (body.type !== "INSERT" || body.table !== "notifications") return new Response("ignored", { status: 200 });
    row = body.record as Row;
  } catch {
    return new Response("bad request", { status: 400 });
  }

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const { data: p, error } = await db.from("profiles").select("fcm_token, language, notification_prefs")
    .eq("id", row.user_id).maybeSingle();
  if (error) return new Response(`profile: ${error.message}`, { status: 500 });
  if (!p?.fcm_token) return new Response("no token", { status: 200 });
  const g = group(row.kind);
  if (g !== "deals" && (p.notification_prefs ?? {})[g] === false) return new Response("turned off", { status: 200 });

  const t = TEXT[row.kind] ?? { en: ["DigiArht", "Open the app"], ur: ["ڈیجی آڑھت", "ایپ کھولیں"] };
  const [title, bodyTpl] = p.language === "en" ? t.en : t.ur;
  const body = bodyTpl.replace("{amount}", rs(row.data?.amount));

  const sa = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT") ?? "{}");
  if (!sa.client_email || !sa.private_key || !sa.project_id) {
    return new Response("FIREBASE_SERVICE_ACCOUNT missing", { status: 500 });
  }
  // FCM data values must be strings; the app opens the listing or deal from these (lib/main.dart)
  const data: Record<string, string> = { kind: row.kind, notification_id: String(row.id) };
  for (const [k, v] of Object.entries(row.data ?? {})) if (v !== null && v !== undefined) data[k] = String(v);

  const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
    method: "POST",
    headers: { Authorization: `Bearer ${await accessToken(sa)}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      message: {
        token: p.fcm_token,
        notification: { title, body },
        data,
        android: { priority: "high", notification: { sound: "default" } },
      },
    }),
  });
  if (res.status === 404) {
    const txt = await res.text();
    if (txt.includes("UNREGISTERED")) {
      await db.from("profiles").update({ fcm_token: null }).eq("id", row.user_id);   // app removed or token old
    }
    return new Response(`fcm ${res.status}: ${txt}`, { status: 200 });
  }
  if (!res.ok) return new Response(`fcm ${res.status}: ${await res.text()}`, { status: 502 });
  return new Response("sent", { status: 200 });
});
