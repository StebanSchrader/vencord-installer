# vencord-installer

Generic Vencord (desktop, built from source) updater: clone/pull, `pnpm install`, plugin hooks, `pnpm build`, `pnpm inject`.

## Windows

Requires only `node`. Run:

```bash
node update-vencord.mjs
```

Missing `git` and `pnpm` are installed, and `pnpm` is upgraded to the version Vencord needs.

The Vencord checkout lives in `Vencord/` (gitignored). Plugins hook in via `hooks/`, see [hooks/README.md](hooks/README.md). `orionQuests` ships built in.

## Linux

Requires `git`, `pnpm`, `node`. Run:

```bash
./update-vencord.sh
```

After the build it deploys to Vesktop (`~/.config/vesktop`) and to `~/.config/Vencord/dist` for Discord (native or Flatpak), then tells you whether Discord still needs `pnpm inject` (with `sudo` for a system Flatpak). `VENCORD_SKIP_DEPLOY=1 ./update-vencord.sh` stops right after the build.

## macOS

Requires `node` (git and pnpm are installed if missing). Run:

```bash
./update-vencord-macos.sh
```

It deploys to Vesktop (`~/Library/Application Support/vesktop`) if present, quits Discord (stable, PTB, Canary), loads Vencord from Discord's `discord_desktop_core` module and restarts Discord. `Discord.app` itself is left untouched: since Discord's launcher (0.0.424), patching its `app.asar` like `pnpm inject` does breaks the code signature and macOS refuses to open it. Rerun the script after a Discord update. If macOS asks whether your terminal may access Discord's data, allow it. `VENCORD_SKIP_DEPLOY=1 ./update-vencord-macos.sh` stops right after the build.
