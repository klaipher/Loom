# Fork changes

## Frame rates and image requests

- `FrameRates.swift` (`LoomFrameRates`) gives each `CAAnimation` a range by its motion: geometry 80-120 Hz, loops, shaders and
  progress 30-60 Hz, fades the system's own. New upstream animations need a range as well (`FrameRatesTests`). `LoomImageRequest`
  has a public initialiser with `priority` and `cancel` (`0a6721c69`).

## Swift 6 and strict memory safety

- `LoomView.backgroundPublisher` captures the synchronized runtime reference, reads it anew for each update and releases the lock before delivery. Keep the runtime replacement and 5,000-row tests when syncing upstream (`0927f332a`).

- `Package.swift` applies the settings to every Swift target in one loop. Keep new upstream code clean under them: state shared
  between threads sits inside its lock, hosts' hooks stay on the main actor, and `docs/unsafe-inventory.json` only goes down.
- New upstream code needs explicit `any`, an `import` of every module whose members it uses, and `public import` where its
  public API needs the module. An `async` function that must leave the caller's actor is `@concurrent`.
- `P2Buffer` and `P3Buffer` subscripts are checked. New upstream loops use them as they are; `subscript(unchecked:)` is for a loop
  that a benchmark shows to be slower and whose indices are checked before it.
- Static members of the view plugins that only read a document stay `nonisolated`: hosts call them off the main thread.

## Invocation boundaries

- View plugin input callbacks run on the main actor. Installing plugins and
  measuring content still support non-UI contexts. Keep the synchronous fixture
  entry point compatible while migrating the caller graph.

## Renderer ownership and testing

- Handoffs last for the owning renderer's transaction. Use the nested-render
  regression in ImageIdentityHandoffTests when updating the layer cache.
- The record shape table, recent slot and identifier counter share a lock.
  On modern systems use Mutex directly. Preserve the older package runtime path.
- Window tests must not depend on completion of the system's window-order
  transition. Keep the real split animation ticker observable on a live display.

## UI and service isolation

- Keep the UI on the main actor and match the client protocols when importing
  upstream. In particular check menu installation, modal events, layer ownership,
  rendering callbacks, editor commands and audio plugin teardown.
- Capture protection prepares masks in bounded batches. Recheck stale requests
  before creating their layers. The queue must release completed closures even
  if more requests are still pending (CaptureMaskDeliveryTests).
- Each test runtime has a separate clock. A scene entering while model cleanup
  runs must see a consistent cache. Preserve the navigation query test through
  the runtime and distinguish missing state from a valid null answer.
- Registry and catalog readers keep a stable view of each revision, including
  during updates. Exercise material warmup with both repeated requests and a
  synchronous cache miss. Check the split ticker on a live display.

- LoomUI is in the Swift 6 language mode. When importing upstream UI code, keep
  its statics and callbacks isolated as they are here, keep state inside
  `LoomLocked` rather than next to an `NSLock`, and write `unsafe` at unsafe uses.
  Shared state of the layers goes into `LoomMainState` (main thread only,
  checked in debug builds), not into a `nonisolated(unsafe)` static: the unsafe
  inventory test counts those. What a theme switch changes in a `TextBox` is
  behind its lock, because another queue may be drawing the same box.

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

## Editor layout

The side margins of EmptyHintView in LoomEditorWindow.swift yield when a pane is narrower than their combined width. The stack stays centered at zero width. The 24-point margins remain in effect when space permits. This is suitable for upstream. On sync, run the collapse and reopen case in EditorFocusLayoutTests.

The browser, text editor and completion panels initialize child frames from their available bounds and stored divider positions. This avoids a temporary zero-width constraint on the text ruler, sidebar or documentation panel. Layout after the first pass stays under the existing constraints. On sync, check initial layout and the drag-and-drop, editor and panel UI tests.

The inspector and library browser use the same dimensions during initialization and after divider placement. The initial layout can now accommodate the toolbar and the documentation content. On sync, check text-field snapshots and the library search and insertion tests.
