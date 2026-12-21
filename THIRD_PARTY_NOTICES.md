# Third-party software and data

SEditor's own source code is MIT licensed (see `LICENSE`). It depends on the following packages. None of them is
copied into this repository except `public/vendor/jszip.min.js`; the rest are installed with `npm install`.

| Component | License | Notes |
|---|---|---|
| [ws](https://github.com/websockets/ws) | MIT | WebSocket server |
| [JSZip](https://github.com/Stuk/jszip) 3.10 | MIT **or** GPL-3.0-or-later | We use it under **MIT**. Vendored as `public/vendor/jszip.min.js` (its license banner is kept in the file). Bundles pako (MIT + Zlib). |
| [nspell](https://github.com/wooorm/nspell) | MIT | Hunspell-compatible spell checker |
| dictionary-en, dictionary-en-gb | MIT and BSD (SCOWL) | Required / optional English dictionaries |
| dictionary-nl | BSD-3-Clause **or** CC-BY-3.0 | Optional. Attribution: OpenTaal (opentaal.org) |
| dictionary-fr | MPL-2.0 | Optional. Grammalecte / Olivier R. |
| dictionary-sv | LGPL-3.0 | Optional. © Göran Andersson |
| dictionary-es | GPL-3.0 **or** LGPL-3.0 **or** MPL-1.1 | Optional. Use under LGPL-3.0 or MPL-1.1 |
| dictionary-de | GPL-2.0 **or** GPL-3.0 | Optional. igerman98, © Björn Jacke |

## Why the non-English dictionaries are optional
The dictionaries are data files loaded at run time, installed separately by `npm install` (they are `optionalDependencies`),
so the MIT licence of SEditor is unaffected. **If you redistribute a bundle that includes them** (for example a zip or an app
with `node_modules` inside), you must ship each dictionary's licence text (found in `node_modules/dictionary-*/license`) and
offer its source, and for `dictionary-de` the bundle's dictionary part falls under the GPL. Distributing without those
extras (`npm install --omit=optional`) avoids all copyleft terms.

## Native apps
- **macOS app** (`mac/`): Swift, SwiftUI and AppKit only; no third-party packages. Uses the system font and Georgia by name (not bundled).
  Apple SF Symbols appear only as ordinary UI glyphs, never in the logo or app icon (those are drawn in code).
- **Windows app** (`windows/`): WPF on .NET (MIT). The published `SEditor.exe` is self-contained and includes the .NET runtime (MIT).
  Fonts (Georgia, Segoe UI, Consolas) are referenced by name, not bundled.

## Trademarks
"Microsoft", "Word", "Windows", "WPF", "OpenDocument", "macOS", "Apple", "SF Symbols", "Grammarly" and other names are
trademarks of their owners and are used only to describe compatibility. SEditor is not affiliated with or endorsed by them.
