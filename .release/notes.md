# Slate 0.6.2.2

## Highlights
- **Custom New Tab Backgrounds:** Set any photo (PNG, JPG, HEIC, WebP, GIF, TIFF) as your New Tab background via the bottom-right photo button or **Settings → Appearance**, with automatic luminance-adaptive contrast for the Slate icon and Apple-style capsule omnibox.
- **Minimalist Slate Web Inspector (`⌥⌘I`):** Built-in Slate-native Inspector (Elements picker & live CSS tweaks, Console REPL, Network monitor, Storage viewer) plus 1-click access to the full native WebKit Inspector and right-click **Inspect Element**.
- **First-Launch Intro Experience:** Bundled the full-screen, translucent `Slate-Orbit-IV` intro launch (replayable anytime via **Slate → Replay Intro…** or **Settings → About**).
- **External App Deep Links:** Full support for `figma://`, `slack://`, `linear://`, `notion://`, `zoommtg://`, `vscode://`, and other macOS app handoffs with a native confirmation sheet.
- **Native Per-Tab WebKit Mute:** Silences all frames, iframes, Shadow DOM players, and WebAudio at the WebKit audio-mixer level so muted tabs never leak sound when another tab plays audio.
- **Twitch Live Chat Stability:** Removed external live-chat DOM pruning that could trigger React commit crashes and unmount Twitch chat.
- **UI & Theme Polish:** True pitch black (`#000000`) and pure white (`#FFFFFF`) are now Slate's default Dark/Light accent (flipping cleanly between modes), plus instant adaptive omnibox theme syncing (including BFCache back-navigation), high-contrast Slate AI chat cursor/send controls, compact icon-only Space pill when sidebar space is tight, and cleaner Slate AI message headers.
