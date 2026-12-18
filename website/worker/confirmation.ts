import type { Locale } from "../app/locales";
import type { EmailEnv } from "./types";
import { dashboardRoute } from "../app/locales";
import { waitlistCopy } from "../components/waitlistCopy";

const designLabel = { en: "Your design", "zh-CN": "你的设计", "zh-TW": "你的設計", ja: "送信した設計" };

const escape = (value: string) => String(value).replace(/[&<>"']/g, char => `&#${char.charCodeAt(0)};`);

export const emailLocale = (locale: unknown): Locale =>
  typeof locale === "string" && Object.hasOwn(waitlistCopy, locale) ? locale as Locale : "en";

export function confirmationEmail(locale: Locale, designName: string, siteUrl: string) {
  const copy = waitlistCopy[locale];
  const label = designLabel[locale];
  const dashboard = siteUrl + dashboardRoute(locale);
  const html = `<!doctype html>
<html lang="${locale}">
<body style="margin:0;padding:32px 16px;background:#f4f4f5;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;color:#18181b">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr><td align="center">
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:520px;background:#ffffff;border-radius:12px;padding:32px">
      <tr><td>
        <p style="margin:0 0 24px;font-size:13px;letter-spacing:.08em;text-transform:uppercase;color:#71717a">VibeHardware</p>
        <h1 style="margin:0 0 12px;font-size:22px;line-height:1.3">${escape(copy.saved)}</h1>
        <p style="margin:0 0 20px;font-size:15px;line-height:1.6">${escape(copy.follow)}</p>
        <p style="margin:0 0 24px;padding:12px 16px;background:#f4f4f5;border-radius:8px;font-size:14px">${escape(label)}: <strong>${escape(designName)}</strong></p>
        <p style="margin:0 0 24px"><a href="${escape(dashboard)}" style="display:inline-block;padding:12px 20px;border-radius:999px;background:#18181b;color:#ffffff;font-size:14px;font-weight:600;text-decoration:none">${escape(copy.openDashboard)}</a></p>
        <p style="margin:0 0 24px;font-size:13px;line-height:1.6;color:#71717a">${escape(copy.terms)}</p>
        <a href="${escape(siteUrl)}" style="font-size:14px;color:#18181b">${escape(siteUrl.replace(/^https?:\/\//, ""))}</a>
      </td></tr>
    </table>
  </td></tr></table>
</body>
</html>`;
  const text = `${copy.saved}\n\n${copy.follow}\n\n${label}: ${designName}\n\n${copy.openDashboard}: ${dashboard}\n\n${copy.terms}\n\n${siteUrl}`;
  return { subject: `VibeHardware: ${copy.saved}`, html, text };
}

/**
 * Email the submission through Flowcy's admin email API. The idempotency key
 * makes retries safe: Flowcy sends at most one confirmation per design.
 */
export async function sendConfirmation(env: EmailEnv, { designId, email, designName, locale }: {
  designId: string; email: string; designName: string; locale?: unknown;
}) {
  if (!env.FLOWCY_EMAIL_TOKEN) return false;
  const base = (env.FLOWCY_URL || "https://flowcy.dev").replace(/\/$/, "");
  const response = await fetch(base + "/api/v1/admin/emails", {
    method: "POST", redirect: "manual", signal: AbortSignal.timeout(15000),
    headers: { Authorization: "Bearer " + env.FLOWCY_EMAIL_TOKEN, "Content-Type": "application/json" },
    body: JSON.stringify({
      to: email,
      fromName: "VibeHardware",
      ...confirmationEmail(emailLocale(locale), designName, env.SITE_URL),
      idempotencyKey: "vibehardware-design:" + designId,
    }),
  });
  if (!response.ok) throw new Error("Flowcy email failed (" + response.status + ")");
  return true;
}
