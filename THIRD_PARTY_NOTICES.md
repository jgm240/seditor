# Third-party software and data

SEditor's own source code is licensed under the **GNU General Public License v3.0 or later** (see `LICENSE`). It depends on the following packages. None of them is
copied into this repository except `public/vendor/jszip.min.js`; the rest are installed with `npm install`.

| Component | License | Notes |
|---|---|---|
| [ws](https://github.com/websockets/ws) | MIT | WebSocket server |
| [JSZip](https://github.com/Stuk/jszip) 3.10 | MIT **or** GPL-3.0-or-later | We use it under **GPL-3.0-or-later** (the MIT option is equally fine). Vendored as `public/vendor/jszip.min.js` (its license banner is kept in the file). Bundles pako (MIT + Zlib). |
| [nspell](https://github.com/wooorm/nspell) | MIT | Hunspell-compatible spell checker |
| dictionary-en, dictionary-en-gb | MIT and BSD (SCOWL) | Required / optional English dictionaries |
| dictionary-nl | BSD-3-Clause **or** CC-BY-3.0 | Optional. Used under **BSD-3-Clause** (CC-BY-3.0 is not GPLv3-compatible). Credit: OpenTaal (opentaal.org) |
| dictionary-fr | MPL-2.0 | Optional. Grammalecte / Olivier R. |
| dictionary-sv | LGPL-3.0 | Optional. © Göran Andersson |
| dictionary-es | GPL-3.0 **or** LGPL-3.0 **or** MPL-1.1 | Optional. Used under GPL-3.0 / LGPL-3.0 |
| dictionary-de | GPL-2.0 **or** GPL-3.0 | Optional. Used under **GPL-3.0**. igerman98, © Björn Jacke |

## License compatibility
Everything above is compatible with distributing SEditor under GPL-3.0-or-later: MIT, BSD, ISC, Zlib and MPL-2.0 are
GPL-compatible, LGPL-3.0 may be combined with GPL-3.0, and the dual-licensed packages are used under their GPL-compatible option.
The only listed option that is *not* GPLv3-compatible is CC-BY-3.0 (dictionary-nl), which we do not use.

**When you distribute binaries or bundles** (release zips, an app with `node_modules` inside) you must ship this repository's
`LICENSE`, each dictionary's licence text (`node_modules/dictionary-*/license`) and offer the corresponding source. The release
binaries link back to this repository for the source. The non-English dictionaries stay optional (`npm install --omit=optional`).

## Native apps
- **macOS app** (`mac/`): Swift, SwiftUI and AppKit only; no third-party packages. Uses the system font and Georgia by name (not bundled).
  Apple SF Symbols appear only as ordinary UI glyphs, never in the logo or app icon (those are drawn in code).
- **Windows app** (`windows/`): WPF on .NET (MIT). The published `SEditor.exe` is self-contained and includes the .NET runtime (MIT).
  Fonts (Georgia, Segoe UI, Consolas) are referenced by name, not bundled.

## Trademarks
"Microsoft", "Word", "Windows", "WPF", "OpenDocument", "macOS", "Apple", "SF Symbols", "Grammarly" and other names are
trademarks of their owners and are used only to describe compatibility. SEditor is not affiliated with or endorsed by them.
