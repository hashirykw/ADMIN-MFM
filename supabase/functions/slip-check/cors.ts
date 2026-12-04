// Only the website may send slips from a browser.
const ALLOWED = new Set(["https://mohammadfazilmaniya.com", "https://www.mohammadfazilmaniya.com", "http://localhost:8099", "http://localhost:8098"]);
export function cors(req: Request): Record<string, string> {
  const origin = req.headers.get("origin") ?? "";
  return {
    "Access-Control-Allow-Origin": ALLOWED.has(origin) ? origin : "https://mohammadfazilmaniya.com",
    "Access-Control-Allow-Headers": "content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}
export const json = (req: Request, body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors(req), "Content-Type": "application/json" } });
