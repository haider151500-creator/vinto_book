// supabase/functions/push/index.ts
// Edge Function: إرسال Push عبر FCM HTTP v1 باستخدام Service Account
// - يكتشف project ref تلقائياً من req.url (فلا تحتاج SUPABASE_URL كسيكرت)
// - يدعم الإرسال إلى user_id (من جدول device_tokens) أو مباشرة بقائمة tokens
// - يحوّل كل مفاتيح/قيم data إلى نصوص (كما يتطلب FCM)
// - ينظّف التوكنات غير الصالحة من جدول device_tokens تلقائياً
// - CORS كامل + سجلات واضحة
// ⚠️ تأكد أن deno.json يحتوي: { "functions": { "verify_jwt": false } }

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import * as jose from "https://esm.sh/jose@4.14.4";

type JsonRecord = Record<string, string>;
type PushReq = {
  // أحدهما مطلوب: user_id أو tokens
  user_id?: string;           // المستلم (يُجاب من جدول device_tokens)
  to_user_id?: string;        // alias
  tokens?: string[];          // إن أردت الإرسال المباشر بدون استعلام

  // المحتوى
  title?: string;
  body?: string;
  data?: Record<string, string | number | boolean>;

  // خيارات
  dry_run?: boolean;          // لا يرسل فعلًا، يتحقق فقط
  apns_sound?: string;        // iOS: اسم الصوت (default)
  android_channel_id?: string;// Android: channel id إن احتجت
};

// مفاتيح البيئة (أسماء قياسية + دعم اسم بديل لمفتاح الخدمة)
const SUPABASE_SERVICE_ROLE_KEY =
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SERVICE_ROLE_KEY") ?? "";
const FCM_PROJECT_ID   = Deno.env.get("FCM_PROJECT_ID")   ?? "";
const FCM_CLIENT_EMAIL = Deno.env.get("FCM_CLIENT_EMAIL") ?? "";
const FCM_PRIVATE_KEY  = (Deno.env.get("FCM_PRIVATE_KEY") ?? "").replace(/\\n/g, "\n");

if (!SUPABASE_SERVICE_ROLE_KEY || !FCM_PROJECT_ID || !FCM_CLIENT_EMAIL || !FCM_PRIVATE_KEY) {
  console.error(
    "Missing one of required envs: SUPABASE_SERVICE_ROLE_KEY/FCM_PROJECT_ID/FCM_CLIENT_EMAIL/FCM_PRIVATE_KEY"
  );
}

function projectRefFromUrl(u: string): string | null {
  try {
    // مثال: argrjkyhwjatasminliw.functions.supabase.co
    const host = new URL(u).host;
    const ref = host.split(".")[0];
    return ref || null;
  } catch {
    return null;
  }
}

async function getAccessToken(): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const payload = {
    iss: FCM_CLIENT_EMAIL,
    sub: FCM_CLIENT_EMAIL,
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  };
  const pk = await jose.importPKCS8(FCM_PRIVATE_KEY, "RS256");
  const jwt = await new jose.SignJWT(payload)
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .sign(pk);

  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });
  if (!res.ok) {
    const t = await res.text();
    throw new Error(`OAuth token err: ${res.status} ${t}`);
  }
  const json = await res.json() as { access_token: string };
  return json.access_token;
}

Deno.serve(async (req) => {
  const ref = projectRefFromUrl(req.url);
  const SUPABASE_URL = ref ? `https://${ref}.supabase.co` : undefined;
  if (!SUPABASE_URL) {
    return new Response(JSON.stringify({ error: "Cannot detect project ref" }), { status: 500 });
  }

  const sb = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
    global: { headers: { "x-application-name": "push-edge-fn" } },
  });

  // CORS
  const cors = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "*",
    "Access-Control-Allow-Methods": "POST,OPTIONS",
    "Content-Type": "application/json",
  };
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: cors });
  }
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), { status: 405, headers: cors });
  }

  try {
    const payload = (await req.json().catch(() => ({}))) as Partial<PushReq>;
    const user_id = String(payload.user_id ?? payload.to_user_id ?? "");
    const tokensIn = Array.isArray(payload.tokens) ? payload.tokens.filter(t => !!t && t.trim() !== "") : [];
    const title = String(payload.title ?? "إشعار جديد");
    const bodyText = String(payload.body ?? "");
    const dryRun = Boolean(payload.dry_run ?? false);
    const apnsSound = String(payload.apns_sound ?? "default");
    const androidChannelId = payload.android_channel_id;

    // احرص على تحويل data إلى نصوص (FCM يشترطها)
    const data: JsonRecord | undefined = payload.data
      ? Object.fromEntries(Object.entries(payload.data).map(([k, v]) => [String(k), String(v)]))
      : undefined;

    if ((!user_id && tokensIn.length === 0) || !title) {
      return new Response(
        JSON.stringify({ error: "Missing fields: require (user_id or tokens[]) and title" }),
        { status: 400, headers: cors }
      );
    }

    // اجلب التوكنات من القاعدة إن لم تُرسل tokens يدويًا
    let tokens: string[] = [...tokensIn];
    if (tokens.length === 0 && user_id) {
      const { data: rows, error } = await sb
        .from("device_tokens")
        .select("token")
        .eq("user_id", user_id);

      if (error) {
        console.error("DB error:", error);
        return new Response(JSON.stringify({ error: error.message }), { status: 500, headers: cors });
      }

      tokens = (rows ?? [])
        .map((r: any) => String(r.token || ""))
        .filter((t) => t.length > 0);
    }

    // إزالة التكرارات
    tokens = Array.from(new Set(tokens));

    if (tokens.length === 0) {
      console.warn("no tokens for request:", { user_id, tokensInLen: tokensIn.length });
      return new Response(JSON.stringify({ ok: true, sent: 0, reason: "no tokens" }), {
        status: 200,
        headers: cors,
      });
    }

    const accessToken = await getAccessToken();

    type SendResult = { token: string; ok: boolean; status: number; resp?: unknown; removed?: boolean };
    const results: SendResult[] = [];

    // إرسال لكل توكن على حدة (v1 يدعم إرسال لوجهة واحدة/طلب)
    for (const tok of tokens) {
      const msg = {
        message: {
          token: tok,
          notification: { title, body: bodyText },
          data,
          android: {
            priority: "high",
            notification: {
              sound: "default",
              click_action: "FLUTTER_NOTIFICATION_CLICK",
              ...(androidChannelId ? { channel_id: androidChannelId } : {}),
            },
          },
          apns: {
            headers: { "apns-priority": "10" },
            payload: { aps: { sound: apnsSound } },
          },
        },
        ...(dryRun ? { validate_only: true } : {}),
      };

      const res = await fetch(
        `https://fcm.googleapis.com/v1/projects/${FCM_PROJECT_ID}/messages:send`,
        {
          method: "POST",
          headers: {
            "Content-Type": "application/json; charset=utf-8",
            Authorization: `Bearer ${accessToken}`,
          },
          body: JSON.stringify(msg),
        },
      );

      let resp: any = undefined;
      try { resp = await res.json(); } catch { /* ignore */ }

      const entry: SendResult = { token: tok, ok: res.ok, status: res.status, resp };
      results.push(entry);

      if (!res.ok) {
        console.error("FCM send error:", res.status, resp);

        // تنظيف التوكنات غير الصالحة (أكثر رسائل الأخطاء شيوعًا)
        const msgText = typeof resp?.error?.message === "string" ? resp.error.message as string : "";
        const looksUnregistered =
          msgText.includes("Requested entity was not found") ||
          msgText.includes("UNREGISTERED") ||
          msgText.includes("NotRegistered") ||
          msgText.includes("invalid-argument");

        if (looksUnregistered) {
          try {
            // احذف التوكن من الجدول
            if (user_id) {
              await sb.from("device_tokens").delete().match({ user_id, token: tok });
            } else {
              await sb.from("device_tokens").delete().eq("token", tok);
            }
            entry.removed = true;
          } catch (e) {
            console.warn("Failed to remove bad token:", tok, e);
          }
        }
      }
    }

    const sentCount = results.filter(r => r.ok).length;
    return new Response(JSON.stringify({ ok: true, sent: sentCount, total: tokens.length, dryRun, results }), {
      status: 200,
      headers: cors,
    });
  } catch (e) {
    console.error("Unhandled error:", e);
    return new Response(JSON.stringify({ error: String(e) }), {
      status: 500,
      headers: cors,
    });
  }
});
