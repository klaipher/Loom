# Fork changes

## Runtime and editor ownership

Based on TelegramMessenger/Loom at 2bd5d6bfd3d170f2041bcc1e3e046d9d4307e6ed.

- Synchronous theme updates use the same parallel raster path as other commits.
  Waiting on a separate queue can prevent the main thread from progressing when
  dispatch workers are occupied. The renderer keeps the ordering of draw jobs
  and checks each layer generation before assignment.
- Closing an editor invalidates in-flight compilation results. Window lifetime
  tests cover reopening, simultaneous windows and content release.
- Audio payload registration and cache accounting use separate synchronized
  state. A decode that races payload replacement cannot overwrite the new entry.
  Release of a scope evicts its cached clips when its final owner leaves.
- The compiler checks transfer of immutable library declarations, layout and
  media value types. UI operations are isolated at their owners. Bulk data and
  callbacks that can carry live state retain their own lifetime constraints.
- Text runs share optional attribute storage until mutation. Editing a copy
  leaves the source value intact.

## Sync checks

Run `swift test`, including ThemeRasterProgressTests, EditorCompilationLifetimeTests,
AudioCacheOwnershipTests, StyleAndSpansCOWTests and UnsafeInventoryTests.
Compare strict concurrency diagnostics using the same SDK and language mode.
Run `scripts/unsafe-diff.sh` against the previous pin. Public actor isolation
changes require a source compatibility check of each host application.
