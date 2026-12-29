# Town Forge provider (vendored generator core)

This directory vendors only the pure procedural generation core from:

- Project: Obsidian TTRPG Community — Town Forge
- Upstream: https://github.com/Obsidian-TTRPG-Community/Town-Forge
- Upstream version inspected: 1.3.1
- Upstream commit pinned for this vendor snapshot: `c776de9ee486b18fa393688a88504fb5566b9bb2`
- License: MIT (full upstream license is preserved in \`vendor/LICENSE\`)
- Scope: deterministic settlement/landscape generation modules only. No Obsidian plugin UI, file APIs, pin scripting, or external plugin dependencies are included.

The local adapter is in \`src/index.ts\`. It uses Town Forge engine 2 to produce structured scene geometry, then converts the source scene into a GeoJSON-like feature collection while retaining the complete source scene for lossless future re-rendering or migration.

## Build and test

\`\`\`sh
npm install
npm run build
npm test
\`\`\`

The provider is not yet connected to the live GM Masası screen or Supabase. It is an isolated, tested generation adapter so that source geometry can be evaluated before any live storage/UI integration.
