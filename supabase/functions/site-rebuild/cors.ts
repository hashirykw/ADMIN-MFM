// Only the admin panel and the website may call these functions from a browser.
const ALLOWED = new Set([
  "https://admin.mohammadfazilmaniya.com",
  "https://mohammadfazilmaniya.com",
  "http://localhost:8080", "http://localhost:8092",
]);
export function cors(req: Request): Record<string, string> {
  const origin = req.headers.get("origin") ?? "";
  return {
    "Access-Control-Allow-Origin": ALLOWED.has(origin) ? origin : "https://admin.mohammadfazilmaniya.com",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}
export const json = (req: Request, body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors(req), "Content-Type": "application/json" } });
