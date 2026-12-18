"use client";
import type { Locale, Copy } from "../app/locales";
import type { Colors, Screen } from "./parts";

import { useEffect, useRef, useState } from "react";
import dynamic from "next/dynamic";
import { ArrowDown, ArrowUp, ArrowUpRight, Box, ChevronDown, Globe, Play, SlidersHorizontal, X } from "lucide-react";
import { dashboardRoute, languages, repositoryUrl, route } from "../app/locales";
import { parts } from "./parts";
import { trackEvent, TrackedLink } from "./Analytics";
import Film from "./Film";
import Inspector from "./Inspector";
import MacDownload, { MacReleaseProvider } from "./MacDownload";
import VoicePad from "./VoicePad";
import { waitlistCopy } from "./waitlistCopy";
import styles from "./Workbench.module.css";

type Panel = "editor" | "model" | "film";

const ModelViewer = dynamic(() => import("./ModelViewer"));
const initialScreen: Screen = { technology: "oled", type: "wave", color: "#85ffca" };
const layerSteps = { face: 1, board: 2, tray: 3 };
const defaultParts = [2, 2, 17, 12];

// Buttons and manual scrolling use the same positions along the sticky section.
function useLayers(count: number) {
  const track = useRef<HTMLDivElement>(null);
  const stage = useRef<HTMLDivElement>(null);
  const [step, setStep] = useState(0);

  function spacing(track: HTMLElement, stage: HTMLElement) {
    // Reserve half an interval for the fully revealed enclosure before unpinning.
    const intervals = count - 1 + 0.5;
    return (track.offsetHeight - stage.offsetHeight) / intervals;
  }

  useEffect(() => {
    function update() {
      if (!track.current || !stage.current) return;
      // A hidden or remounting stage has no scroll range yet.
      const interval = spacing(track.current, stage.current);
      if (interval <= 0) return;
      const position = -track.current.getBoundingClientRect().top / interval;
      const progress = Math.max(0, Math.min(count - 1, position));
      // Scrub the layers continuously. Only change the copy at a step boundary.
      stage.current.style.setProperty("--layer-progress", String(progress));
      setStep(Math.round(progress));
    }
    if (!track.current || !stage.current) return;
    const observer = new ResizeObserver(update);
    observer.observe(track.current);
    observer.observe(stage.current);
    window.addEventListener("scroll", update, { passive: true });
    update();
    return () => {
      observer.disconnect();
      window.removeEventListener("scroll", update);
    };
  }, [count]);

  function goTo(index: number) {
    if (!track.current || !stage.current) return;
    window.scrollTo({
      top: window.scrollY + track.current.getBoundingClientRect().top + index * spacing(track.current, stage.current),
      behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth",
    });
  }

  return { track, stage, step, goTo };
}

export default function Workbench({ locale, copy, children }: { locale: Locale; copy: Copy; children: React.ReactNode }) {
  const { track, stage, step, goTo } = useLayers(copy.steps.length);
  const dialog = useRef<HTMLDialogElement>(null);
  const [panel, setPanel] = useState<Panel | null>(null);
  const waitlist = waitlistCopy[locale];
  const [selected, setSelected] = useState(2);
  const [colors, setColors] = useState<Colors>({});
  const [screen, setScreen] = useState(initialScreen);
  const part = parts.find(p => p.id === selected)!;
  const { title, text } = copy.steps[step];
  const pad = { locale, colors, screen };

  function open(name: Panel) {
    setPanel(name);
    dialog.current?.showModal();
    trackEvent("panel_open", { panel: name });
  }

  // Older links and emails used `/?waitlist=open`. Designs now live on the dashboard.
  useEffect(() => {
    const status = new URLSearchParams(location.search).get("waitlist");
    if (status) location.replace(dashboardRoute(locale) + "?waitlist=" + encodeURIComponent(status));
  }, [locale]);

  function customize(id: number) {
    setSelected(id);
    open("editor");
  }

  return (
    <MacReleaseProvider>
      <main>
        <div ref={track} className={styles.track}>
          <div ref={stage} className={styles.stage}>
            <header className={styles.header}>
              <a className={styles.brand} href={route(locale)}>
                <span aria-hidden="true"><i /><i /><i /></span>VibeHardware
              </a>
              <label className={styles.language}>
                <Globe size={17} /> <span>{languages[locale]}</span> <ChevronDown size={14} />
                <select aria-label={copy.language} value={locale}
                  onChange={e => window.location.assign(route(e.target.value))}>
                  {Object.entries(languages).map(([key, name]) =>
                    <option key={key} lang={key} value={key}>{name}</option>)}
                </select>
              </label>
              <button className={styles.import} aria-label={copy.upload} data-testid="import-model" onClick={() => open("model")}>
                <Box size={17} /> <span>{copy.upload}</span>
              </button>
              <TrackedLink destination="dashboard" placement="header"
                className={styles.waitlist} aria-label={waitlist.trigger} href={dashboardRoute(locale)}>
                <span>{waitlist.trigger}</span><span>{waitlist.short}</span><ArrowUpRight size={16} />
              </TrackedLink>
            </header>
            <section className={styles.hero}>
              <div className={styles.intro}>
                <div className={styles.platforms}>macOS <span>+</span> iOS</div>
                <div key={step} className={styles.story}>
                  <h1>{title[0]}<br />{title[1]}<span>{title[2]}</span></h1>
                  <p>{text}</p>
                </div>
                <div className={styles.actions}>
                  <button data-testid="customize" onClick={() => customize(defaultParts[step])}>
                    <SlidersHorizontal size={17} /> {copy.edit}
                  </button>
                  <button data-testid="watch-film" onClick={() => open("film")}>
                    <Play size={16} fill="currentColor" /> {copy.film}
                  </button>
                </div>
                <MacDownload label={copy.download} placement="hero" className={styles.download} />
              </div>
              <div className={styles.device} title={copy.choose}>
                <VoicePad {...pad} step={step} scrollDriven onSelect={customize} active={!panel} />
              </div>
            </section>
            <div className={styles.controls}>
              <nav className={styles.layers} aria-label={copy.layers}>
                {copy.steps.map(({ name }, index) => (
                  <button key={name} aria-current={step === index ? "step" : undefined}
                    onClick={() => goTo(index)}>
                    <span aria-hidden="true">0{index + 1}</span>{name}
                  </button>
                ))}
              </nav>
              <span className={styles.scroll}>{copy.scroll} <ArrowDown size={17} /></span>
            </div>
          </div>
        </div>
        {children}
      </main>
      <footer className={styles.footer}>
        <span>{copy.rendered} <a href="https://github.com/rxtech-lab/MotionSwift">MotionSwift</a></span>
        <TrackedLink destination="github" placement="footer" href={repositoryUrl}>
          {copy.view} <ArrowUpRight size={15} />
        </TrackedLink>
        <button onClick={() => goTo(0)}>{copy.top} <ArrowUp size={15} /></button>
      </footer>
      <dialog ref={dialog} className={styles.dialog} data-panel={panel} aria-labelledby="panel-title"
        onClose={() => setPanel(null)} onClick={e => {
          if (e.target === e.currentTarget) dialog.current?.close();
        }}>
        <header>
          <h2 id="panel-title">{panel && { editor: copy.editor, model: copy.upload, film: copy.demoTitle }[panel]}</h2>
          <button aria-label={copy.close} onClick={() => dialog.current?.close()}><X size={19} /></button>
        </header>
        {panel === "editor" && (
          <div className={styles.editor}>
            <div className={styles.preview}>
              <VoicePad {...pad} step={layerSteps[part.layer]} onSelect={setSelected} />
            </div>
            <Inspector {...pad} selected={selected} onSelect={setSelected} onScreen={setScreen}
              onColor={(id, color) => setColors(current => ({ ...current, [id]: color }))}
              onReset={() => { setScreen(initialScreen); setColors({}); }} />
          </div>
        )}
        {panel === "model" && <ModelViewer locale={locale} />}
        {panel === "film" && <Film locale={locale} />}
      </dialog>
    </MacReleaseProvider>
  );
}
