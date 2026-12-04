// VOYA family AI proxy: logged-in, allow-listed users call Claude with the server's key.
import { createClient } from "npm:@supabase/supabase-js@2";

const MODELS = ["claude-sonnet-5-5", "claude-haiku-5-5", "claude-opus-5-5"];
const DEFAULT_MODEL = "claude-sonnet-5-5";
const ORIGINS = ["https://coolmelons.github.io", "http://localhost:8000", "http://127.0.0.1:8000"];

function cors(req: Request) {
  const o = req.headers.get("origin") ?? "";
  return {
    "access-control-allow-origin": ORIGINS.includes(o) ? o : ORIGINS[0],
    "access-control-allow-headers": "authorization, x-client-info, apikey, content-type",
    "access-control-allow-methods": "POST, OPTIONS",
    "vary": "origin",
  };
}
const json = (req: Request, status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors(req), "content-type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, 405, { error: "method" });

  const url = Deno.env.get("SUPABASE_URL")!;
  let svc = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  try { const ks = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); svc = ks.default ?? Object.values(ks)[0] ?? svc; } catch { /* legacy key only */ }
  const admin = createClient(url, svc, { auth: { persistSession: false } });
  const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: u, error: ue } = await admin.auth.getUser(token);
  if (ue || !u?.user?.email) return json(req, 401, { error: "login" });
  const user = u.user;

  // Every account is created by the admin (sign-ups are off), so any signed-in user may use it.
  // A row in ai_allow overrides the daily limit for that email (0 blocks the account).
  const { data: row } = await admin.from("ai_allow").select("daily_limit").ilike("email", user.email!).maybeSingle();
  const allow = { daily_limit: row?.daily_limit ?? 40 };
  if (allow.daily_limit <= 0) return json(req, 403, { error: "not_granted" });
  const key = Deno.env.get("ANTHROPIC_API_KEY");

  let body: any;
  try { body = await req.json(); } catch { return json(req, 400, { error: "body" }); }

  if (body?.ping) {
    const day = new Date(Date.now() + 9 * 3600e3).toISOString().slice(0, 10);
    const { data: use } = await admin.from("ai_usage").select("n").eq("user_id", user.id).eq("day", day).maybeSingle();
    return json(req, 200, { ok: !!key, used: use?.n ?? 0, limit: allow.daily_limit });
  }
  if (!key) return json(req, 503, { error: "server_nokey" });
  if (!Array.isArray(body?.content) || JSON.stringify(body.content).length > 12_000_000) return json(req, 400, { error: "body" });

  const { data: n } = await admin.rpc("ai_bump", { uid: user.id, lim: allow.daily_limit });
  if (n === null || n === undefined) return json(req, 429, { error: "quota", limit: allow.daily_limit });

  const model = MODELS.includes(body.model) ? body.model : DEFAULT_MODEL;
  const run = () => callClaude(key, model, body, admin, user.id);

  // Web-search requests can take a minute or more: answer at once with a job id,
  // finish in the background, and let the app read the result from ai_jobs.
  if (body.async) {
    const { data: job, error: je } = await admin.from("ai_jobs").insert({ user_id: user.id }).select("id").single();
    if (je || !job) return json(req, 500, { error: "job" });
    const work = run().then(async (res) => {
      if (res.ok) await admin.from("ai_jobs").update({ status: "done", result: { content: res.content }, finished_at: new Date().toISOString() }).eq("id", job.id);
      else await admin.from("ai_jobs").update({ status: "error", error: `${res.status} ${res.detail ?? ""}`.trim(), finished_at: new Date().toISOString() }).eq("id", job.id);
    }).catch(async (e) => {
      await admin.from("ai_jobs").update({ status: "error", error: String(e).slice(0, 300), finished_at: new Date().toISOString() }).eq("id", job.id);
    });
    // @ts-ignore EdgeRuntime is provided by Supabase
    EdgeRuntime.waitUntil(work);
    return json(req, 202, { job: job.id, used: n, limit: allow.daily_limit });
  }

  const res = await run();
  if (!res.ok) return json(req, res.status === 429 ? 429 : 502, { error: res.status === 429 ? "rate_limited" : "upstream", status: res.status, detail: res.detail });
  return json(req, 200, { content: res.content, used: n, limit: allow.daily_limit });
});

async function callClaude(key: string, model: string, body: any, admin: any, uid: string) {
  const tools = body.search ? [{ type: "web_search_20250305", name: "web_search", max_uses: 4 }] : undefined;
  const messages: any[] = [{ role: "user", content: body.content }];
  const content: any[] = [];
  const usage = { input_tokens: 0, output_tokens: 0 };
  let out: any = {}, status = 200;
  // A web-search turn can pause (stop_reason "pause_turn"); send it back to let Claude continue.
  for (let i = 0; i < 4; i++) {
    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "content-type": "application/json", "x-api-key": key, "anthropic-version": "2023-06-01" },
      body: JSON.stringify({ model, max_tokens: Math.min(+body.max_tokens || 4000, 8000), messages, ...(tools ? { tools } : {}) }),
    });
    out = await r.json().catch(() => ({}));
    status = r.status;
    if (!r.ok) break;
    content.push(...(out.content ?? []));
    usage.input_tokens += out.usage?.input_tokens ?? 0;
    usage.output_tokens += out.usage?.output_tokens ?? 0;
    if (out.stop_reason !== "pause_turn") break;
    messages.push({ role: "assistant", content: out.content });
  }
  await admin.rpc("ai_tokens", { uid, i: usage.input_tokens, o: usage.output_tokens });
  if (status >= 400) {
    console.error("anthropic", status, JSON.stringify(out?.error ?? out).slice(0, 500));
    return { ok: false, status, detail: out?.error?.message as string | undefined };
  }
  return { ok: true, status, content: content.filter((c) => c.type === "text").map((c) => ({ type: "text", text: c.text })) };
}
