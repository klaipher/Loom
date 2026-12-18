# Changelog

## Unreleased

- Keep synchronous theme drawing responsive when the asynchronous worker queue is occupied.
  Do not apply stale editor output after close. Preserve the newest registered audio and
  discard results from removed registrations. Protect shared caches, keep text style
  copy-on-write semantics and isolate UI entry points (commit 8755856).
