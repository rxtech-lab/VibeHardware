import type { DesignStatus } from "../lib/types";
import styles from "./Dashboard.module.css";

const progress: DesignStatus[] = ["received", "reviewing", "accepted", "building", "shipped"];

/** Each review stage as done, current, upcoming or declined. */
export function timeline(status: DesignStatus) {
  const order: DesignStatus[] = status === "declined" ? ["received", "reviewing", "declined"] : progress;
  const current = order.indexOf(status);
  return order.map((name, index) => ({
    name,
    state: name === "declined" ? "declined" : index < current || (index === current && name === "shipped") ? "done"
      : index === current ? "current" : "upcoming",
  }));
}

export function StatusBadge({ status, label }: { status: DesignStatus; label: string }) {
  return <span className={styles.badge} data-status={status}><i aria-hidden="true" />{label}</span>;
}

export const formatDate = (value: string, locale: string) =>
  new Intl.DateTimeFormat(locale, { dateStyle: "medium", timeStyle: "short" }).format(new Date(value));

export const formatSize = (bytes: number, locale: string) =>
  new Intl.NumberFormat(locale, { style: "unit", unit: bytes < 1048576 ? "kilobyte" : "megabyte", maximumFractionDigits: 1 })
    .format(bytes < 1048576 ? bytes / 1024 : bytes / 1048576);
