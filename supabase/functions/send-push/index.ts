// Supabase Edge Function: send-push
// Dispatches instant FCM HTTP v1 push notifications for:
//   - scene_cheer (someone cheered your scene)
//   - friend_request (someone sent you a co-star invite)
//   - friend_accepted (someone accepted your co-star invite)
//   - daily_reminder (server-scheduled daily soundtrack reminder)
//
// Zero external npm dependencies: uses Deno Web Crypto + native fetch.
// Required Edge Function Secrets:
//   - FIREBASE_SERVICE_ACCOUNT_JSON : Full JSON contents of your Firebase service account key
//   - PUSH_WEBHOOK_SECRET           : Shared secret matching Vault 'push_webhook_secret'
// Provided automatically by Supabase:
//   - SUPABASE_URL
//   - SUPABASE_SERVICE_ROLE_KEY

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

interface DailyRecipient {
  user_id: string;
  local_date: string;
}

const DAILY_MESSAGES = [
  "what's today's soundtrack? pick a song before the credits roll.",
  "scene unfilmed – one song, one line, and today's in the reel.",
  "the director is waiting… what song scored your day?",
  "roll camera: today's scene still needs a soundtrack.",
  "before the lights go out – what did today sound like?",
];

const SHORT_WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const SHORT_MONTHS = [
  "Jan",
  "Feb",
  "Mar",
  "Apr",
  "May",
  "Jun",
  "Jul",
  "Aug",
  "Sep",
  "Oct",
  "Nov",
  "Dec",
];

let cachedAccessToken: { token: string; expiresAt: number } | null = null;

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function base64UrlEncodeBytes(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlEncodeString(str: string): string {
  return base64UrlEncodeBytes(new TextEncoder().encode(str));
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const clean = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(clean);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

async function getGoogleAccessToken(sa: ServiceAccount): Promise<string> {
  if (cachedAccessToken && Date.now() < cachedAccessToken.expiresAt) {
    return cachedAccessToken.token;
  }

  const now = Math.floor(Date.now() / 1000);
  const header = base64UrlEncodeString(
    JSON.stringify({ alg: "RS256", typ: "JWT" }),
  );
  const claimSet = base64UrlEncodeString(
    JSON.stringify({
      iss: sa.client_email,
      scope: "https://www.googleapis.com/auth/firebase.messaging",
      aud: "https://oauth2.googleapis.com/token",
      iat: now,
      exp: now + 3600,
    }),
  );

  const signingInput = `${header}.${claimSet}`;
  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(sa.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    new TextEncoder().encode(signingInput),
  );
  const assertion = `${signingInput}.${base64UrlEncodeBytes(new Uint8Array(signature))}`;

  const tokenRes = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });

  if (!tokenRes.ok) {
    const errBody = await tokenRes.text();
    throw new Error(`Google OAuth token exchange failed (${tokenRes.status}): ${errBody}`);
  }

  const tokenData = await tokenRes.json();
  if (!tokenData.access_token) {
    throw new Error("Google OAuth response did not contain access_token");
  }

  cachedAccessToken = {
    token: tokenData.access_token as string,
    expiresAt: Date.now() + 50 * 60 * 1000,
  };
  return cachedAccessToken.token;
}

function formatDayLabel(isoDate: string): string {
  const parts = isoDate.split("-");
  if (parts.length !== 3) return isoDate;
  const y = Number(parts[0]);
  const m = Number(parts[1]);
  const d = Number(parts[2]);
  if (!y || !m || !d) return isoDate;
  const dt = new Date(Date.UTC(y, m - 1, d));
  return `${SHORT_WEEKDAYS[dt.getUTCDay()]}, ${SHORT_MONTHS[m - 1]} ${d}`;
}

function dailyMessageForDate(isoDate: string): string {
  const parts = isoDate.split("-");
  if (parts.length !== 3) return DAILY_MESSAGES[0];
  const m = Number(parts[1]) || 1;
  const d = Number(parts[2]) || 1;
  return DAILY_MESSAGES[(d + m) % DAILY_MESSAGES.length];
}

function supabaseHeaders(serviceRoleKey: string): HeadersInit {
  return {
    "apikey": serviceRoleKey,
    "Authorization": `Bearer ${serviceRoleKey}`,
    "Content-Type": "application/json",
  };
}

async function fetchSingleRow<T>(
  supabaseUrl: string,
  serviceRoleKey: string,
  path: string,
): Promise<T | null> {
  const res = await fetch(`${supabaseUrl}/rest/v1/${path}`, {
    headers: {
      ...supabaseHeaders(serviceRoleKey),
      "Accept": "application/vnd.pgrst.object+json",
    },
  });
  if (!res.ok) return null;
  return (await res.json()) as T;
}

async function fetchUserTokens(
  supabaseUrl: string,
  serviceRoleKey: string,
  userId: string,
): Promise<string[]> {
  const res = await fetch(
    `${supabaseUrl}/rest/v1/device_push_tokens?user_id=eq.${encodeURIComponent(userId)}&select=token`,
    { headers: supabaseHeaders(serviceRoleKey) },
  );
  if (!res.ok) return [];
  const rows = (await res.json()) as Array<{ token: string }>;
  return rows.map((r) => r.token).filter((t) => typeof t === "string" && t.length > 0);
}

async function deleteStaleToken(
  supabaseUrl: string,
  serviceRoleKey: string,
  token: string,
): Promise<void> {
  await fetch(
    `${supabaseUrl}/rest/v1/device_push_tokens?token=eq.${encodeURIComponent(token)}`,
    {
      method: "DELETE",
      headers: supabaseHeaders(serviceRoleKey),
    },
  );
}

async function sendFcmToUser(params: {
  sa: ServiceAccount;
  accessToken: string;
  supabaseUrl: string;
  serviceRoleKey: string;
  userId: string;
  title: string;
  body: string;
  channelId: string;
  data: Record<string, string>;
}): Promise<{ sent: number; failed: number }> {
  const tokens = await fetchUserTokens(
    params.supabaseUrl,
    params.serviceRoleKey,
    params.userId,
  );
  if (tokens.length === 0) return { sent: 0, failed: 0 };

  let sent = 0;
  let failed = 0;
  const fcmUrl = `https://fcm.googleapis.com/v1/projects/${params.sa.project_id}/messages:send`;

  for (const token of tokens) {
    const fcmPayload = {
      message: {
        token,
        notification: {
          title: params.title,
          body: params.body,
        },
        data: params.data,
        android: {
          priority: "HIGH",
          notification: {
            channel_id: params.channelId,
            icon: "ic_notification",
            sound: "default",
          },
        },
        apns: {
          payload: {
            aps: {
              sound: "default",
              badge: 1,
            },
          },
        },
      },
    };

    const res = await fetch(fcmUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Authorization": `Bearer ${params.accessToken}`,
      },
      body: JSON.stringify(fcmPayload),
    });

    if (res.ok) {
      sent++;
    } else {
      failed++;
      const errText = await res.text();
      console.error(`FCM send failed (${res.status}): ${errText}`);
      if (
        res.status === 404 ||
        errText.includes("UNREGISTERED") ||
        errText.includes("INVALID_ARGUMENT")
      ) {
        await deleteStaleToken(params.supabaseUrl, params.serviceRoleKey, token);
      }
    }
  }

  return { sent, failed };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200 });
  }

  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  const expectedSecret = Deno.env.get("PUSH_WEBHOOK_SECRET") ?? "";
  const providedSecret = req.headers.get("x-push-secret") ?? "";
  if (!expectedSecret || !timingSafeEqual(providedSecret, expectedSecret)) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const saRaw = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON") ?? "";

  if (!supabaseUrl || !serviceRoleKey || !saRaw) {
    return new Response(
      JSON.stringify({ error: "Missing server configuration secrets" }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }

  try {
    const sa = JSON.parse(saRaw) as ServiceAccount;
    const accessToken = await getGoogleAccessToken(sa);
    const payload = await req.json();
    const type = String(payload?.type ?? "");

    if (type === "scene_cheer") {
      const sceneId = Number(payload.scene_id);
      const cheererId = String(payload.cheerer_id ?? "");
      if (!sceneId || !cheererId) {
        return new Response(JSON.stringify({ skipped: "missing scene_id or cheerer_id" }), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      }

      const scene = await fetchSingleRow<{ user_id: string; scene_date: string }>(
        supabaseUrl,
        serviceRoleKey,
        `scenes?id=eq.${sceneId}&select=user_id,scene_date`,
      );
      if (!scene || scene.user_id === cheererId) {
        return new Response(JSON.stringify({ skipped: "self-cheer or missing scene" }), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      }

      const cheerer = await fetchSingleRow<{ display_name: string | null; handle: string | null }>(
        supabaseUrl,
        serviceRoleKey,
        `profiles?id=eq.${encodeURIComponent(cheererId)}&select=display_name,handle`,
      );
      const cheererName = cheerer?.display_name?.trim() || "a co-star";
      const cheererHandle = cheerer?.handle?.trim() || "";
      const handleStr = cheererHandle ? ` (${cheererHandle})` : "";
      const dateLabel = formatDayLabel(scene.scene_date);

      const result = await sendFcmToUser({
        sa,
        accessToken,
        supabaseUrl,
        serviceRoleKey,
        userId: scene.user_id,
        title: "NEW CHEER ON YOUR REEL 🍿",
        body: `${cheererName}${handleStr} cheered your scene for ${dateLabel}!`,
        channelId: "reel_invites",
        data: {
          type: "scene_cheer",
          scene_id: String(sceneId),
          cheerer_id: cheererId,
          cheerer_name: cheererName,
          cheerer_handle: cheererHandle,
          scene_date_label: dateLabel,
        },
      });
      return new Response(JSON.stringify({ ok: true, type, ...result }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    if (type === "friend_request") {
      const friendshipId = String(payload.friendship_id ?? "");
      const requesterId = String(payload.requester_id ?? "");
      const addresseeId = String(payload.addressee_id ?? "");
      if (!requesterId || !addresseeId) {
        return new Response(JSON.stringify({ skipped: "missing friendship ids" }), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      }

      const requester = await fetchSingleRow<{ display_name: string | null; handle: string | null }>(
        supabaseUrl,
        serviceRoleKey,
        `profiles?id=eq.${encodeURIComponent(requesterId)}&select=display_name,handle`,
      );
      const inviterName = requester?.display_name?.trim() || "co-star";
      const inviterHandle = requester?.handle?.trim() || "@costar";

      const result = await sendFcmToUser({
        sa,
        accessToken,
        supabaseUrl,
        serviceRoleKey,
        userId: addresseeId,
        title: "IF MY LIFE WAS A MOVIE…",
        body: `${inviterName} (${inviterHandle}) invited you to swap reels!`,
        channelId: "reel_invites",
        data: {
          type: "reel_invite",
          subtype: "friend_request",
          friendship_id: friendshipId,
          requester_id: requesterId,
          inviter_name: inviterName,
          inviter_handle: inviterHandle,
        },
      });
      return new Response(JSON.stringify({ ok: true, type, ...result }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    if (type === "friend_accepted") {
      const friendshipId = String(payload.friendship_id ?? "");
      const requesterId = String(payload.requester_id ?? "");
      const addresseeId = String(payload.addressee_id ?? "");
      if (!requesterId || !addresseeId) {
        return new Response(JSON.stringify({ skipped: "missing friendship ids" }), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      }

      const addressee = await fetchSingleRow<{ display_name: string | null; handle: string | null }>(
        supabaseUrl,
        serviceRoleKey,
        `profiles?id=eq.${encodeURIComponent(addresseeId)}&select=display_name,handle`,
      );
      const friendName = addressee?.display_name?.trim() || "co-star";
      const friendHandle = addressee?.handle?.trim() || "@costar";

      const result = await sendFcmToUser({
        sa,
        accessToken,
        supabaseUrl,
        serviceRoleKey,
        userId: requesterId,
        title: "CO-STAR CONNECTED",
        body: `${friendName} (${friendHandle}) joined your reel ✓`,
        channelId: "reel_invites",
        data: {
          type: "reel_invite",
          subtype: "friend_accepted",
          friendship_id: friendshipId,
          addressee_id: addresseeId,
          friend_name: friendName,
          friend_handle: friendHandle,
        },
      });
      return new Response(JSON.stringify({ ok: true, type, ...result }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    if (type === "daily_reminder") {
      const recipients = Array.isArray(payload.recipients)
        ? (payload.recipients as DailyRecipient[])
        : [];
      let sent = 0;
      let failed = 0;

      for (const r of recipients) {
        if (!r?.user_id || !r?.local_date) continue;
        const msg = dailyMessageForDate(r.local_date);
        const res = await sendFcmToUser({
          sa,
          accessToken,
          supabaseUrl,
          serviceRoleKey,
          userId: r.user_id,
          title: "IF MY LIFE WAS A MOVIE…",
          body: msg,
          channelId: "daily_reminder",
          data: {
            type: "daily_reminder",
            local_date: r.local_date,
          },
        });
        sent += res.sent;
        failed += res.failed;
      }
      return new Response(JSON.stringify({ ok: true, type, sent, failed }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    return new Response(JSON.stringify({ error: `Unsupported push type: ${type}` }), {
      status: 400,
      headers: { "Content-Type": "application/json" },
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    console.error("send-push error:", message);
    return new Response(JSON.stringify({ error: message }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }
});
