"use client";

import Script from "next/script";
import { useEffect, type ComponentProps } from "react";

declare global {
  interface Window {
    dataLayer?: unknown[];
    gtag?: (...args: unknown[]) => void;
  }
}

type LinkParams = {
  destination: "dashboard" | "github" | "login" | "mac_download";
  placement: "header" | "hero" | "showcase" | "delivery" | "footer" | "dashboard";
};

type AnalyticsEvent =
  | ["panel_open", { panel: "film" | "editor" | "model" }]
  | ["section_view", { section_name: "showcase" | "delivery" }]
  | ["cta_click", LinkParams]
  | ["model_import" | "film_complete" | "design_upload_open" | "design_submitted" | "design_view" | "design_deleted"];

export function trackEvent(...event: AnalyticsEvent) {
  try {
    window.gtag?.("event", ...event);
  } catch {
    // A blocked tag must never turn a successful upload or deletion into a failure.
  }
}

export function TrackedLink({ destination, placement, ...props }: ComponentProps<"a"> & LinkParams) {
  return <a {...props} onClick={() => trackEvent("cta_click", { destination, placement })} />;
}

export function GoogleAnalytics({ measurementId }: { measurementId: string }) {
  useEffect(() => {
    // Legacy waitlist links immediately redirect. Count only the destination.
    if (!location.pathname.endsWith("/dashboard") && new URLSearchParams(location.search).get("waitlist")) return;
    if (!window.gtag) {
      window.dataLayer ??= [];
      window.gtag = function () { window.dataLayer!.push(arguments); };
      window.gtag("js", new Date());
      // Each route loads a new document. Config sends the single page_view.
      window.gtag("config", measurementId, {
        page_location: location.origin + location.pathname,
        page_referrer: document.referrer.split(/[?#]/)[0],
        site_locale: document.documentElement.lang,
        allow_google_signals: false,
        allow_ad_personalization_signals: false,
      });
    }

    const observer = new IntersectionObserver(entries => {
      for (const entry of entries) {
        if (entry.intersectionRatio < 0.5) continue;
        observer.unobserve(entry.target);
        trackEvent("section_view", { section_name: entry.target.id === "showcase-title" ? "showcase" : "delivery" });
      }
    }, { threshold: 0.5 });
    document.querySelectorAll("#showcase-title, #delivery-title").forEach(title => observer.observe(title));
    return () => observer.disconnect();
  }, [measurementId]);

  return <Script src={`https://www.googletagmanager.com/gtag/js?id=${measurementId}`} />;
}
