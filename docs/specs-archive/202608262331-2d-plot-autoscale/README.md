# 2D Plots Autoscale to the Whole Trajectory

Status: **merged**. Implemented, verified and reviewed on 2026-08-26.

A 2D (`|xy`) plot stopped autoscaling once its history filled: every series was
kept in one fixed ring buffer, so a point drawn outside the visible range
evicted the oldest point at the same moment it arrived, and the view translated
by exactly the overhang instead of widening. A sliding window is right for a
time series, whose x axis is a scrolling clock, and wrong for a path whose shape
only means something whole.

## What changed
- `store.lua` picks the buffer by kind: a ring for `time`, an append-only path
  carrying its own extent for `xy`. `M.ring_iter` became `M.iter`, since it now
  walks either. A new `max_xy_points` option caps the path (0 lifts the cap) and
  evicts the oldest tenth at once when reached, so the extent is not remeasured
  on every packet.
- `dashboard.lua` stops copying every point into a fresh table each frame when
  the plot needs no transform, which is the lone 2D series case.
- `image.lua` and `braille.lua` skip a segment whose endpoints land on the pixel
  the previous point already covered.

## Verified
All ten acceptance criteria, by headless runs: the span grows with every
outlying point; retention and extent are exact bounded and unbounded; time
series are untouched; clears reset the extent. The raster output is byte
identical to before the change, and 20000 points rasterise in 3.3 ms rather than
10.2 ms. A 100k point frame costs 7 ms against a 20 ms redraw interval and
allocates 32 KB, not one table per point.

## Left open
Two `xy` series pasted into one plot still have their y normalised onto 0..1 by
`build_plot`, which distorts both paths. Recorded in `docs/project.md`.

- `feature.md` — the defect, the requirements and the acceptance criteria
- `plan.md` — the five implementation steps and the AC mapping
