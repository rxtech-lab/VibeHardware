import { dashboardRoute, languages, parsePath, route, translations } from "../locales";
import Workbench from "../../components/Workbench";
import Showcase from "../../components/Showcase";
import Dashboard from "../../components/Dashboard";
import { waitlistCopy } from "../../components/waitlistCopy";

export const dynamicParams = false;
export function generateStaticParams() {
  return Object.keys(languages).flatMap(locale => {
    const path = locale === "en" ? [] : [locale];
    return [{ path }, { path: [...path, "dashboard"] }];
  });
}

const host = process.env.VERCEL_PROJECT_PRODUCTION_URL || process.env.VERCEL_URL;
const origin = process.env.SITE_URL || (host ? "https://" + host : "http://localhost:" + (process.env.PORT || 3000));
const ogLocales = { en: "en_US", "zh-CN": "zh_CN", "zh-TW": "zh_TW", ja: "ja_JP" };

export async function generateMetadata({ params }) {
  const { locale, dashboard } = parsePath((await params).path);
  if (dashboard) {
    return {
      metadataBase: new URL(origin),
      title: "VibeHardware — " + waitlistCopy[locale].dashboard,
      alternates: { canonical: dashboardRoute(locale) },
      robots: { index: false, follow: false },
    };
  }
  const intro = translations[locale].steps[0];
  const title = "VibeHardware — " + intro.title.join(locale === "en" ? " " : "").replace(" .", ".");
  const description = intro.text;
  const image = { url: "/og/" + locale + ".png", width: 1200, height: 630, alt: title };
  return {
    metadataBase: new URL(origin),
    title, description,
    alternates: {
      canonical: route(locale),
      languages: { ...Object.fromEntries(Object.keys(languages).map(l => [l, route(l)])), "x-default": "/" },
    },
    openGraph: {
      title, description, url: route(locale), siteName: "VibeHardware", type: "website",
      locale: ogLocales[locale], alternateLocale: Object.values(ogLocales).filter(l => l !== ogLocales[locale]),
      images: [image],
    },
    twitter: { card: "summary_large_image", title, description, images: [image] },
  };
}

export default async function Page({ params }) {
  const { locale, dashboard } = parsePath((await params).path);
  if (dashboard) return <Dashboard locale={locale} />;
  return <Workbench locale={locale} copy={translations[locale]}><Showcase locale={locale} /></Workbench>;
}
