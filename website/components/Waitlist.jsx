"use client";

import { useEffect, useRef, useState } from "react";
import { ArrowRight, Check, FileBox, FolderOpen, LoaderCircle, LockKeyhole, Upload, X } from "lucide-react";
import { droppedFiles, prepareDesign } from "../lib/design";
import { waitlistCopy } from "./waitlistCopy";
import styles from "./Waitlist.module.css";

async function api(path, data) {
  const response = await fetch("/api/" + path, {
    cache: "no-store", signal: AbortSignal.timeout(data ? 60000 : 15000),
    ...(data && { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(data) }),
  });
  if (response.status === 401) return null;
  if (response.status === 429) throw new Error("limited");
  if (!response.ok) throw new Error(response.status === 422 ? "invalid" : "error");
  return response.json();
}

export default function Waitlist({ locale, result, onBusy }) {
  const t = waitlistCopy[locale];
  const folder = useRef(null);
  const zip = useRef(null);
  const [account, setAccount] = useState(null);
  const [design, setDesign] = useState(null);
  const [busy, setBusy] = useState("loading");
  const [error, setError] = useState(result?.endsWith("-error") ? result : null);
  const [drag, setDrag] = useState(false);
  const entry = account?.entry;

  async function load() {
    setBusy("loading");
    try {
      setAccount(await api("waitlist"));
    } catch {
      setError("unavailable");
    } finally {
      setBusy(null);
    }
  }
  useEffect(() => { load(); }, []);

  async function choose(files) {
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
    onBusy(true);
    setError(null);
    try {
      const ticket = await api("waitlist/upload", { size: design.bytes.length });
      if (ticket && !ticket.entry) {
        const upload = await fetch(ticket.url, {
          method: "PUT", body: design.bytes, credentials: "omit", referrerPolicy: "no-referrer",
          redirect: "error", signal: AbortSignal.timeout(180000),
          headers: { "Content-Type": "application/zip", "If-None-Match": "*" },
        });
        if (!upload.ok) throw new Error("upload");
        setBusy("saving");
      }
      const saved = ticket && !ticket.entry ? await api("waitlist", { id: ticket.id }) : ticket;
      setAccount(saved);
      if (!saved) setError("auth-error");
      setDesign(null);
    } catch (e) {
      setError(["limited", "invalid"].includes(e.message) ? e.message : "error");
    } finally {
      onBusy(false);
      setBusy(null);
    }
  }

  async function logout() {
    setBusy("leaving");
    setError(null);
    try {
      await api("auth/logout", {});
      setAccount(null);
      setDesign(null);
    } catch {
      setError("failedLogout");
    } finally {
      setBusy(null);
    }
  }

  return (
    <div className={styles.panel}>
      {error === "unavailable" ? (
        <button className={styles.primary} onClick={() => { setError(null); load(); }}>{t.retry}</button>
      ) : !account ? (
        <>
          <div className={styles.art} aria-hidden="true">
            {["tray", "board", "face"].map(layer => <img key={layer} src={"/pad/" + layer + ".webp"} alt="" />)}
          </div>
          <h3>{t.intro}</h3>
          <p>{t.description}</p>
          <a className={styles.primary} href={"/api/auth/login?locale=" + locale}>
            {t.login}<ArrowRight size={18} />
          </a>
          <small>{t.terms}</small>
        </>
      ) : (
        <>
          {entry && <div className={styles.check}><Check size={30} /></div>}
          <h3>{entry ? t.saved : t.upload}</h3>
          {entry && <p>{t.follow}</p>}
          <div className={styles.account}><span>{account.email}</span>
            <button onClick={logout} disabled={!!busy}>{t.logout}</button>
          </div>
          {entry || design ? (
            <div className={styles.file}>
              <FileBox size={22} /><strong>{(entry || design).name}</strong>
              {!entry && <button aria-label={t.remove} disabled={!!busy} onClick={() => { setDesign(null); setError(null); }}><X size={18} /></button>}
            </div>
          ) : (
            <div className={styles.drop} data-active={drag}
              onDragOver={e => { e.preventDefault(); setDrag(true); }} onDragLeave={() => setDrag(false)}
              onDrop={e => { e.preventDefault(); if (!busy) choose(droppedFiles(e.dataTransfer)); }}>
              <Upload size={25} />
              <strong>{t.drop}</strong>
              <div className={styles.pickers}>
                <button disabled={!!busy} onClick={() => folder.current.click()}><FolderOpen size={16} />{t.folder}</button>
                <button disabled={!!busy} onClick={() => zip.current.click()}>{t.zip}</button>
              </div>
              <small>{t.hint}</small>
              <input ref={folder} type="file" webkitdirectory="" hidden onChange={e => {
                if (e.target.files.length) choose([...e.target.files]);
                e.target.value = "";
              }} />
              <input ref={zip} type="file" accept=".zip,.vibehardware" hidden onChange={e => {
                if (e.target.files.length) choose([...e.target.files]);
                e.target.value = "";
              }} />
            </div>
          )}
          {!entry && <>
            <small className={styles.privacy}><LockKeyhole size={14} />{t.privacy}</small>
            <button className={styles.primary} disabled={!design || !!busy} onClick={submit}>{t.join}<ArrowRight size={18} /></button>
          </>}
          <small>{t.terms}</small>
        </>
      )}
      {busy && <div className={styles.overlay} role="status"><LoaderCircle size={20} />{t[busy]}</div>}
      {error && !busy && <div role="alert" className={styles.alert}>{t[error]}
        {error !== "unavailable" && <button aria-label="OK" onClick={() => setError(null)}><X size={16} /></button>}
      </div>}
    </div>
  );
}
