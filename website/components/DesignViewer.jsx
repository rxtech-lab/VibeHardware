"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { Check, Download, LoaderCircle, Maximize, X } from "lucide-react";
import { openDesign } from "../lib/design";
import { buildAssembly } from "./assemblyScene";
import { createViewer } from "./scene";
import { formatDate, formatSize, StatusBadge, timeline } from "./designStatus";
import { format, waitlistCopy } from "./waitlistCopy";
import styles from "./Dashboard.module.css";

const tabs = ["overview", "preview", "assembly", "firmware"];

/** Opens one of the visitor's stored designs straight from the Worker and shows it in place. */
export default function DesignViewer({ locale, design }) {
  const t = waitlistCopy[locale];
  const canvas = useRef(null);
  const viewer = useRef(null);
  const scene = useRef(null);
  const [tab, setTab] = useState("overview");
  const [data, setData] = useState(null);
  const [state, setState] = useState("opening");
  const [webgl, setWebgl] = useState(true);
  const [selected, setSelected] = useState(null);
  const [explode, setExplode] = useState(0);

  async function load() {
    setState("opening");
    try {
      const response = await fetch("/api/waitlist/" + design.id, { cache: "no-store", signal: AbortSignal.timeout(60000) });
      if (!response.ok) throw new Error("download");
      setData(openDesign(new Uint8Array(await response.arrayBuffer())));
      setState(null);
    } catch {
      setState("error");
    }
  }
  useEffect(() => { load(); }, [design.id]);

  useEffect(() => {
    if (!data) return;
    let cancelled = false;
    if (!canvas.current.getContext("webgl2", { alpha: true, antialias: true })) {
      setWebgl(false);
      return;
    }
    (async () => {
      const assembly = await buildAssembly(data);
      if (cancelled) return;
      viewer.current = createViewer(canvas.current, index => {
        select(assembly.owner(viewer.current.mesh(index)));
      });
      viewer.current.show(assembly.root);
      scene.current = assembly;
    })().catch(() => setWebgl(false));
    return () => {
      cancelled = true;
      viewer.current?.dispose();
      viewer.current = scene.current = null;
    };
  }, [data]);

  function select(id) {
    setSelected(id);
    viewer.current?.outline(id ? scene.current.object(id) : null);
  }

  function separate(value) {
    setExplode(value);
    if (!scene.current) return;
    scene.current.separate(value);
    viewer.current.outline(selected ? scene.current.object(selected) : null);
  }

  const steps = useMemo(() => data ? [...data.components, ...data.wires]
    .sort((a, b) => a.assembly.step - b.assembly.step || a.id.localeCompare(b.id)) : [], [data]);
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
          {data && <div><dt>{t.assembly}</dt><dd>{format(t.parts, { n: data.components.length })} · {format(t.wires, { n: data.wires.length })}</dd></div>}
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
