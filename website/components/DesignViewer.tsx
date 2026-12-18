"use client";
import type { Locale } from "../app/locales";
import type { Design } from "../lib/types";
import type { OpenDesign } from "../lib/design";

import { useEffect, useEffectEvent, useMemo, useRef, useState } from "react";
import { Check, Download, LoaderCircle, Maximize, X } from "lucide-react";
import { openDesign } from "../lib/design";
import { assemblyItems, buildAssembly } from "./assemblyScene";
import { createViewer, disposeModel } from "./scene";
import { formatDate, formatSize, StatusBadge, timeline } from "./designStatus";
import { format, waitlistCopy } from "./waitlistCopy";
import styles from "./Dashboard.module.css";

const tabs = ["overview", "preview", "assembly", "firmware"] as const;

/** Opens one of the visitor's stored designs straight from the Worker and shows it in place. */
export default function DesignViewer({ locale, design }: { locale: Locale; design: Design }) {
  const t = waitlistCopy[locale];
  const canvas = useRef<HTMLCanvasElement>(null);
  const viewer = useRef<ReturnType<typeof createViewer>>(null);
  const scene = useRef<Awaited<ReturnType<typeof buildAssembly>>>(null);
  const [tab, setTab] = useState<typeof tabs[number]>("overview");
  const [data, setData] = useState<OpenDesign | null>(null);
  const items = useMemo(() => data && assemblyItems(data), [data]);
  const [state, setState] = useState<"opening" | "error" | null>("opening");
  const [webgl, setWebgl] = useState(true);
  const [selected, setSelected] = useState<string | null>(null);
  const [explode, setExplode] = useState(0);

  // The dialog is keyed by design ID. Share the in-flight download across
  // effect replays so it cannot rebuild the scene after interaction starts.
  const loading = useRef(false);
  async function load() {
    if (loading.current) return;
    loading.current = true;
    setState("opening");
    try {
      const response = await fetch("/api/waitlist/" + design.id, { cache: "no-store", signal: AbortSignal.timeout(60000) });
      if (!response.ok) throw new Error("download");
      setData(openDesign(new Uint8Array(await response.arrayBuffer())));
      setState(null);
    } catch {
      setState("error");
    } finally {
      loading.current = false;
    }
  }
  useEffect(() => { load(); }, [design.id]);

  // Assembly steps and the slider can be used while USDZ models are parsing.
  const applyCurrentView = useEffectEvent(() => {
    if (explode) separate(explode);
    else if (selected) viewer.current?.outline(scene.current?.object(selected));
  });

  useEffect(() => {
    if (!data || !items) return;
    let cancelled = false;
    if (!canvas.current?.getContext("webgl2", { alpha: true, antialias: true })) {
      setWebgl(false);
      return;
    }
    (async () => {
      const assembly = await buildAssembly(data, items);
      if (cancelled || !canvas.current) {
        disposeModel(assembly.root);
        return;
      }
      viewer.current = createViewer(canvas.current, index => {
        select(assembly.owner(viewer.current?.mesh(index)));
      }, Boolean(data.product));
      viewer.current.show(assembly.root);
      scene.current = assembly;
      applyCurrentView();
    })().catch(() => setWebgl(false));
    return () => {
      cancelled = true;
      viewer.current?.dispose();
      viewer.current = scene.current = null;
    };
  }, [data, items]);

  function select(id: string | null) {
    setSelected(id);
    viewer.current?.outline(id ? scene.current?.object(id) : null);
  }

  function separate(value: number) {
    setExplode(value);
    if (!scene.current) return;
    scene.current.separate(value);
    if (data?.product) viewer.current?.fit(value);
    viewer.current?.outline(selected ? scene.current?.object(selected) : null);
  }

  const steps = useMemo(() => items ? [...items.components, ...items.wires]
    .sort((a, b) => a.assembly.step - b.assembly.step || a.id.localeCompare(b.id)) : [], [items]);
  const item = steps.find(step => step.id === selected);
  const [status, note] = t.status[design.status] ?? t.status.received;

  return (
    <div className={styles.viewer}>
      <nav className={styles.tabs} role="tablist" aria-label={design.name}>
        {tabs.map(name => (
          <button key={name} role="tab" aria-selected={tab === name} disabled={name !== "overview" && !data}
            onClick={() => setTab(name)}>{t[name]}</button>
        ))}
      </nav>

      <section hidden={tab !== "overview"} className={styles.overview} role="tabpanel" aria-label={t.overview}>
        <div className={styles.current}>
          <StatusBadge status={design.status} label={status} />
          <p>{note}</p>
        </div>
        {design.note && <blockquote className={styles.note}><strong>{t.note}</strong>{design.note}</blockquote>}
        <ol className={styles.timeline}>
          {timeline(design.status).map(({ name, state: step }) => (
            <li key={name} data-state={step}>
              <span>{step === "done" ? <Check size={13} /> : step === "declined" ? <X size={13} /> : null}</span>
              {t.status[name][0]}
            </li>
          ))}
        </ol>
        <dl className={styles.facts}>
          <div><dt>{t.submitted}</dt><dd>{formatDate(design.createdAt, locale)}</dd></div>
          {design.updatedAt !== design.createdAt && <div><dt>{t.updated}</dt><dd>{formatDate(design.updatedAt, locale)}</dd></div>}
          <div><dt>{t.size}</dt><dd>{formatSize(design.size, locale)}</dd></div>
          {items && <div><dt>{t.assembly}</dt><dd>{format(t.parts, { n: items.components.length })}
            {!data?.product && <> · {format(t.wires, { n: items.wires.length })}</>}</dd></div>}
        </dl>
        <a className={styles.download} href={"/api/waitlist/" + design.id} download={design.name + ".zip"}>
          <Download size={16} />{t.download}
        </a>
      </section>

      <section hidden={tab !== "preview"} className={styles.preview} role="tabpanel" aria-label={t.preview}>
        <div className={styles.canvas}>
          <canvas ref={canvas} aria-label={data?.title ?? design.name} />
          {webgl ? (
            <>
              <div className={styles.toolbar}>
                <label>{t.explode}
                  <input type="range" min="0" max="1" step="0.01" value={explode}
                    onChange={e => separate(Number(e.target.value))} />
                </label>
                <button onClick={() => viewer.current?.fit()}><Maximize size={14} />{t.fit}</button>
              </div>
              <p className={styles.hint}>{t.viewHint}</p>
            </>
          ) : <p className={styles.unsupported}>{t.noWebgl}</p>}
        </div>
        {item && (
          <div className={styles.selection}>
            <span>{format(t.step, { n: item.assembly.step })} · {item.assembly.layer}</span>
            <strong>{item.name}</strong>
            <p>{item.assembly.instruction}</p>
            <button aria-label="OK" onClick={() => select(null)}><X size={16} /></button>
          </div>
        )}
      </section>

      <section hidden={tab !== "assembly"} role="tabpanel" aria-label={t.assembly}>
        <ol className={styles.steps}>
          {steps.map(step => (
            <li key={step.id}>
              <button onClick={() => { setTab("preview"); select(step.id); }} aria-current={selected === step.id || undefined}>
                <span>{step.assembly.step}</span>
                <div><strong>{step.name}</strong><small>{step.assembly.layer}</small><p>{step.assembly.instruction}</p></div>
              </button>
            </li>
          ))}
        </ol>
      </section>

      <section hidden={tab !== "firmware"} role="tabpanel" aria-label={t.firmware}>
        <pre className={styles.code}><code>{data?.firmware}</code></pre>
      </section>

      {state && (
        <div className={styles.overlay} role={state === "error" ? "alert" : "status"}>
          {state === "opening" ? <><LoaderCircle size={20} />{t.opening}</> : <>
            {t.openError}<button className={styles.retry} onClick={load}>{t.retry}</button>
          </>}
        </div>
      )}
    </div>
  );
}
