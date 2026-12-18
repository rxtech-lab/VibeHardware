"use client";
import type { Locale } from "../app/locales";
import type { Account, Design } from "../lib/types";

import { useEffect, useRef, useState } from "react";
import dynamic from "next/dynamic";
import { ArrowLeft, ArrowRight, Check, ChevronDown, ChevronRight, FileBox, Globe, LoaderCircle, Plus, Trash2, X } from "lucide-react";
import { dashboardRoute, languages, route, translations } from "../app/locales";
import { api } from "../lib/api";
import { trackEvent, TrackedLink } from "./Analytics";
import DesignUpload from "./DesignUpload";
import { formatDate, formatSize, StatusBadge } from "./designStatus";
import { format, waitlistCopy } from "./waitlistCopy";
import styles from "./Dashboard.module.css";
import panel from "./Waitlist.module.css";
import workbench from "./Workbench.module.css";

const DesignViewer = dynamic(() => import("./DesignViewer"));
type Panel = { kind: "upload" } | { kind: "view" | "delete"; design: Design };

export default function Dashboard({ locale }: { locale: Locale }) {
  const t = waitlistCopy[locale];
  const dialog = useRef<HTMLDialogElement>(null);
  const [account, setAccount] = useState<Account | null>(null);
  const [busy, setBusy] = useState<"loading" | "leaving" | null>("loading");
  const [error, setError] = useState<"unavailable" | "failedLogout" | "auth-error" | "email-error" | "deleteError" | "expired" | null>(null);
  const [toast, setToast] = useState<string | null>(null);
  const [open, setOpen] = useState<Panel | null>(null);
  const removal = open?.kind === "delete" ? open.design : null;
  const viewed = open?.kind === "view" ? open.design : null;
  const [submitting, setSubmitting] = useState(false);
  const [setup, setSetup] = useState<string[] | null>(null);
  const designs = account?.designs ?? [];
  const limit = account?.limit ?? 20;
  const full = designs.length >= limit;

  async function load() {
    setBusy("loading");
    try {
      setAccount(await api("waitlist"));
    } catch (e) {
      setSetup(e instanceof Error && "missing" in e && Array.isArray(e.missing) ? e.missing : null);
      setError("unavailable");
    } finally {
      setBusy(null);
    }
  }

  useEffect(() => {
    const url = new URL(location.href);
    // Next dev uses localhost for the OAuth callback and the Worker's origin checks.
    // Switch before sign-in so the host-only session cookies stay on that host.
    if (process.env.NODE_ENV === "development" && ["127.0.0.1", "[::1]"].includes(url.hostname)) {
      url.hostname = "localhost";
      location.replace(url);
      return;
    }
    const status = url.searchParams.get("waitlist");
    if (status) {
      url.searchParams.delete("waitlist");
      history.replaceState(history.state, "", url);
      if (status === "auth-error" || status === "email-error") setError(status);
    }
    load();
  }, []);

  useEffect(() => {
    if (!toast) return;
    const timer = setTimeout(() => setToast(null), 3200);
    return () => clearTimeout(timer);
  }, [toast]);

  function show(next: Panel) {
    setError(null);
    setOpen(next);
    if (!dialog.current!.open) dialog.current!.showModal();
    if (next.kind === "upload") trackEvent("design_upload_open");
    if (next.kind === "view") trackEvent("design_view");
  }

  async function deleteDesign(design: Design) {
    setSubmitting(true);
    setToast(null);
    try {
      const response = await fetch("/api/waitlist/" + design.id, {
        method: "DELETE", signal: AbortSignal.timeout(60000),
      });
      if (response.status === 401) {
        setAccount(null);
        setError("expired");
        return;
      }
      // Another tab may have removed this design or switched accounts.
      if (response.status === 404) {
        await load();
        return;
      }
      if (response.status !== 204) throw new Error("delete");
      setAccount(current => current && {
        ...current, designs: current.designs.filter(item => item.id !== design.id),
      });
      setToast(t.deleted);
      trackEvent("design_deleted");
    } catch {
      setError("deleteError");
    } finally {
      setSubmitting(false);
      dialog.current?.close();
    }
  }

  async function logout() {
    setBusy("leaving");
    setError(null);
    try {
      await api("auth/logout", {});
      setAccount(null);
    } catch {
      setError("failedLogout");
    } finally {
      setBusy(null);
    }
  }

  const share = (
    <button className={styles.share} disabled={full || !!busy} onClick={() => show({ kind: "upload" })}>
      <Plus size={17} />{t.share}
    </button>
  );

  return (
    <>
      <div className={styles.page}>
        <header className={styles.header}>
          <a className={workbench.brand} href={route(locale)}>
            <span aria-hidden="true"><i /><i /><i /></span>VibeHardware
          </a>
          <label className={workbench.language}>
            <Globe size={17} /> <span>{languages[locale]}</span> <ChevronDown size={14} />
            <select aria-label={translations[locale].language} value={locale}
              onChange={e => window.location.assign(dashboardRoute(e.target.value))}>
              {Object.entries(languages).map(([key, name]) => <option key={key} lang={key} value={key}>{name}</option>)}
            </select>
          </label>
          <a className={styles.home} href={route(locale)}><ArrowLeft size={16} />{t.home}</a>
        </header>

        <main className={styles.main}>
          <div className={styles.heading}>
            <div>
              <h1>{t.dashboard}</h1>
              <p>{account ? t.dashboardIntro : t.description}</p>
            </div>
            {account && share}
          </div>

          {error === "unavailable" ? (
            <div className={styles.empty}>
              <p>{t.unavailable}</p>
              {setup && (
                <p className={styles.setup}>
                  Local API isn’t configured. Add {setup.join(", ")} to <code>website/.env</code>, then reload.
                </p>
              )}
              <button className={panel.primary} onClick={() => { setError(null); load(); }}>{t.retry}</button>
            </div>
          ) : !account ? (
            busy ? null : (
              <div className={styles.empty}>
                <div className={panel.art} aria-hidden="true">
                  {["tray", "board", "face"].map(layer => <img key={layer} src={"/pad/" + layer + ".webp"} alt="" />)}
                </div>
                <h2>{t.intro}</h2>
                <p>{t.dashboardSignIn}</p>
                <TrackedLink destination="login" placement="dashboard"
                  className={panel.primary} href={"/api/auth/login?locale=" + locale}>
                  {t.login}<ArrowRight size={18} />
                </TrackedLink>
                <small>{t.terms}</small>
              </div>
            )
          ) : (
            <>
              <div className={styles.meta}>
                <span>{account.email}</span>
                <span>{format(t.count, { n: designs.length, limit })}</span>
                <button onClick={logout} disabled={!!busy}>{t.logout}</button>
              </div>
              {full && <p className={styles.full}>{format(t.full, { limit })}</p>}
              {designs.length ? (
                <ul className={styles.list}>
                  {designs.map(design => {
                    const [label, description] = t.status[design.status] ?? t.status.received;
                    return (
                      <li key={design.id}>
                        <button className={styles.openDesign} onClick={() => show({ kind: "view", design })} aria-label={t.open + ": " + design.name}>
                          <span className={styles.icon}><FileBox size={22} /></span>
                          <span className={styles.summary}>
                            <strong>{design.name}</strong>
                            <small>{t.submitted} {formatDate(design.createdAt, locale)} · {formatSize(design.size, locale)}</small>
                            <small className={styles.description}>{design.note || description}</small>
                          </span>
                          <StatusBadge status={design.status} label={label} />
                          <ChevronRight className={styles.chevron} size={18} />
                        </button>
                        <button className={styles.trash} disabled={!!busy} title={t.deleteDesign}
                          aria-label={t.deleteDesign + ": " + design.name} onClick={() => show({ kind: "delete", design })}>
                          <Trash2 size={18} />
                        </button>
                      </li>
                    );
                  })}
                </ul>
              ) : (
                <div className={styles.empty}>
                  <FileBox size={34} />
                  <strong>{t.empty}</strong>
                  <p>{t.emptyHint}</p>
                  {share}
                </div>
              )}
              <small className={styles.terms}>{t.terms}</small>
            </>
          )}
        </main>
      </div>

      <dialog ref={dialog} className={workbench.dialog} data-panel={viewed ? "design" : "waitlist"}
        aria-labelledby="dashboard-dialog-title" aria-describedby={removal ? "delete-details" : undefined}
        onCancel={e => { if (submitting) e.preventDefault(); }}
        onClose={() => setOpen(null)}
        onClick={e => { if (!submitting && e.target === e.currentTarget) dialog.current!.close(); }}>
        <header>
          <h2 id="dashboard-dialog-title">{removal ? t.deleteTitle : viewed?.name ?? t.upload}</h2>
          <button disabled={submitting} aria-label={translations[locale].close} onClick={() => dialog.current!.close()}>
            <X size={19} />
          </button>
        </header>
        {open?.kind === "upload" && (
          <div className={panel.panel}>
            <DesignUpload locale={locale} limit={limit} onBusy={setSubmitting}
              onSignedOut={() => { dialog.current!.close(); setAccount(null); setError("auth-error"); }}
              onSaved={({ design, ...next }) => { setAccount(next); setToast(t.saved); show({ kind: "view", design }); }} />
            <small>{t.terms}</small>
          </div>
        )}
        {viewed && <DesignViewer key={viewed.id} locale={locale} design={viewed} />}
        {removal && (
          <div className={styles.confirm}>
            <div id="delete-details">
              <strong>{removal.name}</strong>
              <small>{t.submitted} {formatDate(removal.createdAt, locale)} · {formatSize(removal.size, locale)}</small>
              <p>{t.deleteWarning}</p>
            </div>
            <footer>
              <button autoFocus disabled={submitting} onClick={() => dialog.current!.close()}>{t.cancel}</button>
              <button disabled={submitting} onClick={() => deleteDesign(removal)}><Trash2 size={16} />{t.deleteDesign}</button>
            </footer>
            {submitting && <div className={styles.overlay} role="status"><LoaderCircle size={18} />{t.deleting}</div>}
          </div>
        )}
      </dialog>

      {busy && <div className={styles.toast} role="status"><LoaderCircle className={styles.spin} size={18} />{t[busy]}</div>}
      {!busy && toast && <div className={styles.toast} role="status"><Check size={18} />{toast}</div>}
      {!busy && error && error !== "unavailable" && (
        <div className={styles.toast} data-tone="error" role="alert">{t[error]}
          <button aria-label="OK" onClick={() => setError(null)}><X size={16} /></button>
        </div>
      )}
    </>
  );
}
