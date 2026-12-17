CREATE TABLE IF NOT EXISTS waitlist (
  rxlab_id TEXT PRIMARY KEY NOT NULL,
  email TEXT NOT NULL,
  design_name TEXT NOT NULL,
  object_key TEXT NOT NULL UNIQUE,
  size_bytes INTEGER NOT NULL CHECK (size_bytes BETWEEN 1 AND 41943040),
  joined_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
