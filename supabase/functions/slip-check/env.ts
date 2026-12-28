// the Anthropic key and the Resend webhook signing secret, read from the function's environment
export const KEY = (Deno.env.get("ANTHROPIC_API_KEY") ?? "").trim();
export const HEAD = { "x-api-key": KEY, "anthropic-version": "2023-06-01", "content-type": "application/json" };
export const webhookSecret = () => (Deno.env.get("RESEND_WEBHOOK_SECRET") ?? "").replace(/^whsec_/, "");
export const API = Deno.env.get("ANTHROPIC_API_URL") ?? "https://api.anthropic.com/v1/messages";
