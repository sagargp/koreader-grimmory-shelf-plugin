# grimmory-shelf-sync

KOReader plugin that syncs a [Grimmory](https://github.com/grimmory-tools/grimmory) (formerly Booklore) OPDS shelf down to your e-reader. Point it at a shelf URL, tap sync, books appear.

## What it does

Grimmory lets you organize books into shelves. This plugin takes one of those shelves and mirrors it to a folder on the device. It will download anything that's on the shelf but not locally present, and optionally delete anything that's been removed from the shelf. It only ever touches files it put there itself, so your other books won't be affected.

## Installation

Copy the `grimmory_shelf_sync.koplugin/` folder into KOReader's `plugins/` directory and restart KOReader. It'll show up under **Tools → Grimmory Shelf Sync**.

## Setup

**Tools → Grimmory Shelf Sync → Configure** opens a settings form:

- **OPDS URL** — the shelf feed URL from Grimmory, e.g. `https://grimmory.example.com/api/v1/odps/catalog?shelfId=4`
- **Username / Password** — only needed if your Grimmory instance has auth enabled
- **Download folder** — where books land on the device, defaults to KOReader's home directory
- **Delete missing** — toggle on if you want books removed from the shelf to also get removed locally

## Syncing

**Tools → Grimmory Shelf Sync → Sync now**.

## SimpleUI QuickAction

If you use [SimpleUI](https://github.com/doctorhetfield-cmd/simpleui.koplugin), the plugin shows up in the QuickAction plugin picker. Add it as a tile and it'll trigger a sync directly from the homescreen.