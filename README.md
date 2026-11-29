# Voxel Forest Launcher

The public launcher for **Voxel Forest**. Players and testers install it once; it updates itself, downloads the newest game pack for their channel and starts the game. Same design as the Overheat launcher.

**Install:** download `VoxelForest-Launcher.zip` from the latest `launcher-v*` release, unzip, run `VoxelForest.exe`.

## Hard rule

**This repo never contains server code, secrets or tokens.** It is public. Game packs published here are client builds made from the private `VoxelForest` repo.

## How it works

```
launcher source        Godot project at the repo root (scripts/launcher.gd)
channels/stable.json   manifest for the stable channel
channels/dev.json      manifest for the dev channel
channels/launcher.json newest launcher pack (written by CI), installed launchers update themselves
GitHub Releases        launcher-v<N> (install kit + launcher.pck) and dev-/stable- game packs (game.pck, SHA-256 in the manifest)
```

- Bump `LAUNCHER_VERSION` in `scripts/launcher.gd` and push to `main`: `.github/workflows/launcher.yml` builds the kit and launcher pack, publishes release `launcher-v<N>` and updates `channels/launcher.json`.
- Game packs are published from the private game repo with `tools/publish_pack.sh <godot> <dev|stable>` on the developer's PC. **DEV is private**: packs go to a private update server (access code per friend, never in this repo or on GitHub). Only STABLE builds are published here as public releases.
- Test against local manifests: `-- --channels=http://127.0.0.1:PORT --channel=dev [--auto-play]`.
- Manifest: `version` (`YYYY.MM.DD.HHMM-<sha>`), `commit`, `channel`, `published_unix`, `date`, `pack_url`, `sha256`, `size`, `notes`, optional `server`, optional `args` (game start arguments, e.g. `--map=pit`), `min_launcher`.
