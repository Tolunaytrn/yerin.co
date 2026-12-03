// Admin: bir işletmeye giriş hesabı (e-posta + şifre) oluşturur veya bağlar.
// Yalnızca app_admins tablosundaki kullanıcılar çağırabilir.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const authHeader = req.headers.get("Authorization") ?? "";

  // Çağıranın admin olduğunu doğrula
  const caller = createClient(url, anonKey, { global: { headers: { Authorization: authHeader } } });
  const { data: isAdmin, error: adminErr } = await caller.rpc("is_admin");
  if (adminErr || isAdmin !== true) return json({ error: "forbidden" }, 403);

  let body: { venue_id?: string; email?: string; password?: string };
  try { body = await req.json(); } catch { return json({ error: "invalid_json" }, 400); }

  const venueId = String(body.venue_id ?? "").trim();
  const email = String(body.email ?? "").trim().toLowerCase();
  const password = String(body.password ?? "");
  if (!venueId) return json({ error: "venue_required" }, 400);
  if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return json({ error: "invalid_email" }, 400);
  if (password && password.length < 6) return json({ error: "weak_password" }, 400);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });

  // Bu e-postanın başka bir işletmeye bağlı olmadığını kontrol et
  const { data: taken } = await admin.from("venue_private").select("venue_id").ilike("owner_email", email).neq("venue_id", venueId).limit(1);
  if (taken && taken.length > 0) return json({ error: "email_in_use" }, 409);

  // Kullanıcıyı bul (küçük kullanıcı tabanı için sayfalı arama)
  let userId: string | null = null;
  for (let page = 1; page <= 20 && !userId; page++) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 200 });
    if (error) return json({ error: "list_failed", detail: error.message }, 500);
    const found = data.users.find((u) => (u.email ?? "").toLowerCase() === email);
    if (found) userId = found.id;
    if (data.users.length < 200) break;
  }

  let created = false;
  if (!userId) {
    if (!password) return json({ error: "password_required" }, 400);
    const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
    if (error || !data.user) return json({ error: "create_failed", detail: error?.message }, 400);
    userId = data.user.id;
    created = true;
  } else if (password) {
    const { error } = await admin.auth.admin.updateUserById(userId, { password });
    if (error) return json({ error: "update_failed", detail: error.message }, 400);
  }

  const { error: upErr } = await admin.from("venue_private")
    .upsert({ venue_id: venueId, owner_id: userId, owner_email: email }, { onConflict: "venue_id" });
  if (upErr) return json({ error: "link_failed", detail: upErr.message }, 400);

  return json({ ok: true, created, user_id: userId });
});
