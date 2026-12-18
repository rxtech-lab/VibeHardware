"use client";

import { createContext, useContext, useEffect, useState } from "react";
import { Download } from "lucide-react";
import { repositoryUrl } from "../app/locales";
import { TrackedLink } from "./Analytics";

const feed = "https://update.vibehardware.dev/appcast.xml";
const sparkle = "http://www.andymatuschak.org/xml-namespaces/sparkle";
const latest = `${repositoryUrl}/releases/latest/download/VibeHardware.dmg`;
const refreshInterval = 60_000;

function readRelease(xml: string) {
  const item = new DOMParser().parseFromString(xml, "application/xml").querySelector("rss > channel > item");
  const version = item?.getElementsByTagNameNS(sparkle, "shortVersionString")[0]?.textContent?.trim();
  const url = item?.querySelector(":scope > enclosure")?.getAttribute("url");
  // Only link to the stable DMG for this exact version in our release repository.
  if (!version || !/^\d+\.\d+\.\d+$/.test(version) ||
      url !== `${repositoryUrl}/releases/download/v${version}/VibeHardware.dmg`) return null;
  return { version, url };
}

const MacRelease = createContext<ReturnType<typeof readRelease>>(null);

export function MacReleaseProvider({ children }: { children: React.ReactNode }) {
  const [release, setRelease] = useState<ReturnType<typeof readRelease>>(null);

  useEffect(() => {
    let request: AbortController | undefined;
    async function refresh() {
      request?.abort();
      if (document.hidden) return;
      request = new AbortController();
      const { signal } = request;
      try {
        // GitHub Pages caches the feed for ten minutes. Share a cache key per minute.
        const minute = Math.floor(Date.now() / refreshInterval);
        const response = await fetch(`${feed}?minute=${minute}`, { signal });
        const next = response.ok ? readRelease(await response.text()) : null;
        if (!signal.aborted) setRelease(next);
      } catch {
        if (!signal.aborted) setRelease(null);
      }
    }
    refresh();
    const timer = window.setInterval(refresh, refreshInterval);
    document.addEventListener("visibilitychange", refresh);
    return () => {
      request?.abort();
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, []);

  return <MacRelease value={release}>{children}</MacRelease>;
}

export default function MacDownload({ label, placement, className }: {
  label: string;
  placement: "hero" | "showcase";
  className: string;
}) {
  const release = useContext(MacRelease);
  return (
    <TrackedLink className={className} destination="mac_download" placement={placement} href={release?.url ?? latest}>
      <Download size={17} aria-hidden />
      <span>{label}</span>
      {release && <small>v{release.version}</small>}
    </TrackedLink>
  );
}
