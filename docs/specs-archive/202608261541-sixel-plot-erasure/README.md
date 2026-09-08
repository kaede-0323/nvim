# Sixel Plot Erasure — not finished

Status: **open**. The spec and plan were written and the implementation was
started, but the pipeline never reached review or archive. Parked here so the
repository root stays clear; pick it up from `plan.md`.

The defect: closing the Teleplot dashboard, or removing a plot with `dd`, paints
a coloured rectangle over the plot area and over the whole pane instead of
erasing the sixel image. `feature.md` records three causes, all reproduced at
byte level in a pty under tmux.

- `feature.md` — the three defects and the acceptance criteria
- `plan.md` — the implementation steps
- `impl-summary.md` — how far the implementation got
