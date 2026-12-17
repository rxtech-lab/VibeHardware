"use client";

import { useEffect, useRef, useState } from "react";
import dynamic from "next/dynamic";
import { ArrowDown, ArrowUp, ArrowUpRight, Box, ChevronDown, Globe, Play, SlidersHorizontal, X } from "lucide-react";
import { languages, repositoryUrl, route } from "../app/locales";
import { parts } from "./parts";
import Film from "./Film";
import Inspector from "./Inspector";
import VoicePad from "./VoicePad";
import { waitlistCopy } from "./waitlistCopy";
import styles from "./Workbench.module.css";

const ModelViewer = dynamic(() => import("./ModelViewer"));
const Waitlist = dynamic(() => import("./Waitlist"));
const initialScreen = { technology: "oled", type: "wave", color: "#85ffca" };
const layerSteps = { face: 1, board: 2, tray: 3 };
const defaultParts = [2, 2, 17, 12];

// Buttons and manual scrolling use the same positions along the sticky section.
function useLayers(count) {
  const track = useRef(null);
  const stage = useRef(null);
  const [step, setStep] = useState(0);

  function spacing() {
    // Reserve half an interval for the fully revealed enclosure before unpinning.
    const intervals = count - 1 + 0.5;
    return (track.current.offsetHeight - stage.current.offsetHeight) / intervals;
  }

  useEffect(() => {
    function update() {
      const position = -track.current.getBoundingClientRect().top / spacing();
      const progress = Math.max(0, Math.min(count - 1, position));
      // Scrub the layers continuously. Only change the copy at a step boundary.
      stage.current.style.setProperty("--layer-progress", progress);
      setStep(Math.round(progress));
    }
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

  function goTo(index) {
    window.scrollTo({
      top: window.scrollY + track.current.getBoundingClientRect().top + index * spacing(),
      behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth",
    });
  }

  return { track, stage, step, goTo };
}

export default function Workbench({ locale, copy, children }) {
  const { track, stage, step, goTo } = useLayers(copy.steps.length);
  const dialog = useRef(null);
  const [panel, setPanel] = useState(null);
  const [result, setResult] = useState(null);
  const [submitting, setSubmitting] = useState(false);
  const waitlist = waitlistCopy[locale];
  const [selected, setSelected] = useState(2);
  const [colors, setColors] = useState({});
  const [screen, setScreen] = useState(initialScreen);
  const part = parts.find(p => p.id === selected);
  const { title, text } = copy.steps[step];
  const pad = { locale, colors, screen };

  function open(name) {
    setPanel(name);
    dialog.current.showModal();
  }

  useEffect(() => {
    const url = new URL(location.href);
    const status = url.searchParams.get("waitlist");
    if (!["open", "auth-error", "email-error"].includes(status)) return;
    url.searchParams.delete("waitlist");
    history.replaceState(history.state, "", url);
    setResult(status);
    open("waitlist");
  }, []);

  function customize(id) {
    setSelected(id);
    open("editor");
  }

  return (
    <>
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
              <button className={styles.waitlist} aria-label={waitlist.trigger} onClick={() => open("waitlist")}>
                <span>{waitlist.trigger}</span><span>{waitlist.short}</span><ArrowUpRight size={16} />
              </button>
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
        <a href={repositoryUrl}>{copy.view} <ArrowUpRight size={15} /></a>
        <button onClick={() => goTo(0)}>{copy.top} <ArrowUp size={15} /></button>
      </footer>
      <dialog ref={dialog} className={styles.dialog} data-panel={panel} aria-labelledby="panel-title"
        onCancel={e => { if (submitting) e.preventDefault(); }}
        onClose={() => { setPanel(null); setResult(null); }} onClick={e => {
          if (!submitting && e.target === e.currentTarget) dialog.current.close();
        }}>
        <header>
          <h2 id="panel-title">{{ editor: copy.editor, model: copy.upload, film: copy.demoTitle, waitlist: waitlist.title }[panel]}</h2>
          <button disabled={submitting} aria-label={copy.close} onClick={() => dialog.current.close()}><X size={19} /></button>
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
        {panel === "waitlist" && <Waitlist locale={locale} result={result} onBusy={setSubmitting} />}
      </dialog>
    </>
  );
}
