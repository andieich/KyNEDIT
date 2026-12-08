# Future ideas / backlog

Not scheduled, no issue tracker entry — just ideas worth remembering for later:

- **Checksum verification on offload** — `OffloadModel` copies files but does not hash-verify them; for an ingest/dailies tool this is usually the single most important safety feature (silent corruption on a bad card/cable). Top priority if this list is ever picked up.
- **Saved/smart searches** — let the user save a filter combination (e.g. "4-star + tagged `select`") as a named quick-filter instead of rebuilding it each session.
- **Duplicate detection** — flag files with identical content (hash or size + first-bytes) across folders/volumes, common after re-ingesting a card or copying to multiple drives.
- **XMP/sidecar export of ratings & tags** — write rating/color/keywords to a `.xmp` sidecar next to each clip so they survive and are visible in Premiere/Resolve/Bridge, not just in kYNEDIT's own SQLite DB.
- **Multi-clip compare view** — side-by-side playback of 2–4 selected clips (takes/angles) during culling; groundwork (thumbs, player) already exists.
- **Capture-date grouping/calendar view** — group the grid by day using `mtime`, handy once folders mix multiple shoot days.
- **Custom/user-defined metadata fields** beyond rating/color/note/tags (e.g. "Scene", "Shot") — lower priority, adds real schema complexity for a feature few apps actually need.
