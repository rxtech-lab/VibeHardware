"use client";
import type { Locale } from "../app/locales";
import type { PreparedDesign } from "../lib/design";
import type { Submission } from "../lib/types";

import { useRef, useState } from "react";
import { ArrowRight, FileBox, FolderOpen, LoaderCircle, LockKeyhole, Upload, X } from "lucide-react";
import { api } from "../lib/api";
import { trackEvent } from "./Analytics";
import { droppedFiles, prepareDesign } from "../lib/design";
import { format, waitlistCopy } from "./waitlistCopy";
import styles from "./Waitlist.module.css";

/**
 * Pick a .vibehardware project, check and zip it in the browser, upload it to a
 * presigned URL, then register it. Render inside a positioned `.panel` so the
 * status overlay covers the whole form.
 */
export default function DesignUpload({ locale, limit = 20, onSaved, onBusy, onSignedOut }: {
  locale: Locale;
  limit: number;
  onSaved: (result: Submission) => void;
  onBusy: (busy: boolean) => void;
  onSignedOut: () => void;
}) {
  const t = waitlistCopy[locale];
  const folder = useRef<HTMLInputElement>(null);
  const zip = useRef<HTMLInputElement>(null);
  const [design, setDesign] = useState<PreparedDesign | null>(null);
  const [busy, setBusy] = useState<"preparing" | "sending" | "saving" | null>(null);
  const [error, setError] = useState<"invalid" | "limited" | "full" | "error" | null>(null);
  const [drag, setDrag] = useState(false);

  async function choose(files: File[] | Promise<File[]>) {
    setDrag(false);
    if (busy) return;
    setBusy("preparing");
    setError(null);
    try {
      setDesign(await prepareDesign(await files));
    } catch {
      setError("invalid");
    } finally {
      setBusy(null);
    }
  }

  async function submit() {
    if (!design || busy) return;
    setBusy("sending");
    onBusy?.(true);
    setError(null);
    try {
      const ticket = await api("waitlist/upload", { size: design.bytes.length });
      if (!ticket) return onSignedOut?.();
      const upload = await fetch(ticket.url, {
        method: "PUT", body: design.bytes, credentials: "omit", referrerPolicy: "no-referrer",
        redirect: "error", signal: AbortSignal.timeout(180000),
        headers: { "Content-Type": "application/zip", "If-None-Match": "*" },
      });
      if (!upload.ok) throw new Error("upload");
      setBusy("saving");
      const saved = await api("waitlist", { id: ticket.id, locale });
      if (!saved) return onSignedOut?.();
      setDesign(null);
      trackEvent("design_submitted");
      onSaved(saved);
    } catch (e) {
      const reason = e instanceof Error ? e.message : "";
      setError(reason === "limited" || reason === "invalid" || reason === "full" ? reason : "error");
    } finally {
      onBusy?.(false);
      setBusy(null);
    }
  }

  return (
    <>
      {design ? (
        <div className={styles.file}>
          <FileBox size={22} /><strong>{design.name}</strong>
          <button aria-label={t.remove} disabled={!!busy} onClick={() => { setDesign(null); setError(null); }}><X size={18} /></button>
        </div>
      ) : (
        <div className={styles.drop} data-active={drag}
          onDragOver={e => { e.preventDefault(); setDrag(true); }} onDragLeave={() => setDrag(false)}
          onDrop={e => { e.preventDefault(); if (!busy) choose(droppedFiles(e.dataTransfer)); }}>
          <Upload size={25} />
          <strong>{t.drop}</strong>
          <div className={styles.pickers}>
            <button disabled={!!busy} onClick={() => folder.current?.click()}><FolderOpen size={16} />{t.folder}</button>
            <button disabled={!!busy} onClick={() => zip.current?.click()}>{t.zip}</button>
          </div>
          <small>{t.hint}</small>
          <input ref={folder} type="file" webkitdirectory="" hidden onChange={e => {
            if (e.target.files?.length) choose([...e.target.files]);
            e.target.value = "";
          }} />
          <input ref={zip} type="file" accept=".zip,.vibehardware" hidden onChange={e => {
            if (e.target.files?.length) choose([...e.target.files]);
            e.target.value = "";
          }} />
        </div>
      )}
      <small className={styles.privacy}><LockKeyhole size={14} />{t.privacy}</small>
      <button className={styles.primary} disabled={!design || !!busy} onClick={submit}>{t.join}<ArrowRight size={18} /></button>
      {busy && <div className={styles.overlay} role="status"><LoaderCircle size={20} />{t[busy]}</div>}
      {error && !busy && <div role="alert" className={styles.alert}>{format(t[error], { limit })}
        <button aria-label="OK" onClick={() => setError(null)}><X size={16} /></button>
      </div>}
    </>
  );
}
