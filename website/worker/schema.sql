-- One row per submitted design. An account can submit several designs.
-- Staff move a design through its review by updating `status` (and optionally
-- `status_note`, shown to the owner) and `updated_at`.
CREATE TABLE IF NOT EXISTS designs (
  id TEXT PRIMARY KEY NOT NULL,
  rxlab_id TEXT NOT NULL,
  email TEXT NOT NULL,
  design_name TEXT NOT NULL,
  object_key TEXT NOT NULL UNIQUE,
  size_bytes INTEGER NOT NULL CHECK (size_bytes BETWEEN 1 AND 41943040),
  status TEXT NOT NULL DEFAULT 'received'
    CHECK (status IN ('received', 'reviewing', 'accepted', 'building', 'shipped', 'declined')),
  status_note TEXT CHECK (status_note IS NULL OR length(status_note) <= 500),
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

CREATE INDEX IF NOT EXISTS designs_by_account ON designs (rxlab_id, created_at DESC);
