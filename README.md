# KOReader Grimmory Shelf Sync Plugin

A KOReader plugin that syncs a [Grimmory](https://github.com/grimmory-tools/grimmory) OPDS shelf into a local folder on your e-ink device.

## Overview

The plugin treats a single Grimmory OPDS shelf as the source of truth for one device. It maintains a dedicated local folder containing exactly the books from that shelf — no Calibre protocol, just plain HTTP + OPDS (Atom XML) + filesystem.

- Books on the shelf but missing locally → downloaded automatically
- Books removed from the shelf → optionally deleted locally
- Only manages files it created, only inside the configured folder

## Features

- One-tap sync from KOReader's Tools menu
- HTTP Basic Auth support for private OPDS feeds
- Configurable local storage directory (defaults to KOReader's home dir or `/mnt/onboard/GrimmorySync`)
- Optional automatic deletion of books removed from the shelf
- Safe filename generation with collision resolution
- Tracks managed files via a mapping file — never touches unmanaged content

## Requirements

- KOReader on an e-ink device (Kindle, Kobo, etc.)
- A running Grimmory instance with OPDS enabled and a shelf configured for the device
- Network connectivity from the device to the Grimmory server

## Installation

1. Copy the `grimmory_shelf_sync.koplugin/` directory into KOReader's `plugins/` folder:
   ```
   koreader/plugins/grimmory_shelf_sync.koplugin/
   ```
2. Restart KOReader.
3. The plugin will appear under **Tools** in the main menu.

## Configuration

Navigate to **Tools → Grimmory Configuration** and set:

| Setting | Description |
|---|---|
| Set URL | OPDS shelf URL (e.g. `https://grimmory.example/opds/shelves/my-device`) |
| Set Username | HTTP Basic Auth username (leave blank if not required) |
| Set Password | HTTP Basic Auth password (leave blank if not required) |
| Delete missing | Toggle — if enabled, books removed from the shelf are deleted locally |

Configuration is saved to `plugins/grimmory_shelf_sync_config.lua` and created with defaults on first run.

## Usage

1. Complete configuration (above) at least once.
2. Open the main menu → **Tools → Grimmory Shelf Sync → Sync now**.
3. Wait for the summary dialog reporting how many books were added or removed.
4. The file browser refreshes automatically (if supported by your KOReader version).

Books are downloaded into the configured `base_dir`. Filenames are derived from OPDS entry titles with safe-character substitution.

## How It Works

```
Sync now
  │
  ├─ Fetch OPDS feed (HTTP GET + Basic Auth)
  ├─ Parse Atom XML → list of entries (id, title, download URL)
  ├─ Load grimmory_shelf_sync_map.lua (tracks what the plugin downloaded)
  │
  ├─ Download phase
  │    For each OPDS entry not already present locally → download & record in map
  │
  ├─ Delete phase (if delete_missing = true)
  │    For each map entry no longer in OPDS feed → delete file & remove from map
  │
  └─ Save updated map → show summary dialog
```

## Configuration Reference

| Key | Type | Default | Description |
|---|---|---|---|
| `opds_url` | string | `""` | Full URL to the Grimmory OPDS shelf for this device |
| `base_dir` | string | KOReader home dir or `/mnt/onboard/GrimmorySync` | Directory where synced books are stored |
| `delete_missing` | boolean | `false` | Delete local books that are no longer on the shelf |
| `auth_username` | string | `""` | HTTP Basic Auth username |
| `auth_password` | string | `""` | HTTP Basic Auth password |

## File Layout

```
grimmory_shelf_sync.koplugin/
  _meta.lua          — Plugin metadata (name, version, author)
  main.lua           — Core sync logic, UI, and menu integration
  insert_menu.lua    — Positions the Grimmory menu after cloud_storage in Tools

plugins/  (runtime-created)
  grimmory_shelf_sync_config.lua   — Persisted configuration
  grimmory_shelf_sync_map.lua      — Maps OPDS entry IDs to local file paths
```

## Version

0.1.0
