# A16.35.0 — isolated scene package

- The workflow starts a temporary PostgreSQL 17 service inside GitHub Actions.
- It installs the current narrative-context RPC definition and a synthetic room fixture.
- It runs the actual A16.35.0 context formatter and prompt text from the pinned HTML source.
- It uploads only the final narrator-facing Markdown input. The temporary database is discarded when the job ends.
- It has no Supabase URL, project key, or connection to a live game room.

Open the workflow artifact named a16-35-0-ayse-input and give the complete Markdown input to Ayşecik in a fresh conversation. Do not add an explanation of the intended evaluation; let her handle the scene as an ordinary GM turn.

Pinned A16.35.0 source blob: 92135f47329df7139670c2d8bf14fe566e067b3a.
