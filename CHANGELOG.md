# Changelog

## Unreleased

- Frame and UI work (7b51ad5, 4729f65, 9c815ee, 0b66790, 2938b33).
  Isolate window, pointer, menu, modal and haptic callbacks. Use typed system
  notifications when available. Keep the original compatibility paths for older systems.
- Bound capture-mask queue work and release finished callbacks as they leave the
  queue (1c823e4). Isolate benchmark UI and per-runtime test clocks. Serialize scene
  cache cleanup against new arrivals (c414c7d, 8593c3d).
- Keep progress state in one synchronization domain (ed1e045). Validate catalog
  entries against a consistent snapshot (bcb1d40). Keep audio, editor, test and
  registry callbacks on their required queues (d2d944f, 3af827c, 4e754f6).
  Coalesce duplicate material warmup requests. Verify stable asset IDs (96a778e).

- Keep synchronous theme drawing responsive when the asynchronous worker queue is occupied.
  Do not apply stale editor output after close. Preserve the newest registered audio and
  discard results from removed registrations. Protect shared caches, keep text style
  copy-on-write semantics and isolate UI entry points (commit 8755856).
