# Changelog

## Unreleased

- 2027-01-01 (`0a6721c69`). Springs and morphs ask for 80-120 Hz, loops and shaders for 30-60 Hz (`LoomFrameRates`). `LoomImageRequest` takes a priority and a cancel callback, so a host can order and drop its drawing.

- 2027-01-01 (`0927f332a`). Background list producers deliver through the current runtime without sending an AppKit view to a worker. The same producer follows runtime replacement.

- 2027-01-01 (`f90503fc0`). Set up the tool inspector and library browser at the correct size on the first frame.

- 2027-01-01 (`51c48c456`). Give the editor split views and documentation panels their initial geometry before Auto Layout runs.

- 2027-01-01 (`b77398604`). The editor can collapse and reopen a pane without conflicting side margins.

- The editor's background compile and the preview's capture no longer inherit the main actor: a debug build stopped at the first
  compile, a release build logged it.
- `loomAssumeMain` (accessibility overrides and layer updates) no longer ends a release build when it runs off the main thread:
  it logs a fault ("Loom", "main thread") and runs in place, as before the annotations. A debug build still stops.
- Every Swift target turns on the six upcoming features `ExistentialAny`, `InternalImportsByDefault`, `MemberImportVisibility`,
  `NonisolatedNonsendingByDefault`, `InferIsolatedConformances` and `ImmutableWeakCaptures`, and a new use of a deprecated call
  and six other clean diagnostic groups is an error; so is a deprecated call in the two C targets. The sources say `any`, import
  what they use and mark the imports their API needs as `public`. No behaviour change: the sources have no `async` functions.
  Instructions per step of `loombench` (`create`, `rows`, `hit`) are unchanged within run-to-run noise.
- Every other target builds in the Swift 6 language mode with strict memory safety as an error, the tests too. Locks own their
  state (`Mutex`, `OSAllocatedUnfairLock`), worker pools use `Atomic`, the grid search walks spans, shared model, mesh and plugin
  tables sit behind locks. Instructions per step are unchanged in `loom2dbench` with one thread; 3D physics joint chains cost
  1.6% more with checked buffer subscripts, mixed scenes 0.4% less.
- 2D particles: a second burst of a surface that grows its buffers keeps the particles already alive; 63 of 64 were lost (4ee471db).
- `P2Buffer` subscripts are bounds-checked like `P3Buffer`; the joint loops, the tree build, body boxes and the particle step use
  `subscript(unchecked:)` after their check (47c208ff). `loom2dbench` with one thread: up to 2.9% more instructions per step.
- Typed throws in the glTF importer, `LoomTiled`, `LoomTilemap.ascii`, `LoomPixelArt`, the audio and archive payloads, `LoomAssetClient`
  and the payload pages (74299b09). `ModelPreviewPayload.decode` and `LoomAssetValuePayload` stay untyped: 1.0-1.6% more
  instructions when typed.
- The document checks and limits of `LoomScenePlugin` are callable off the main actor (dd7f30a1), the editor's compile job is not
  the main actor's (9edaa0bc), and `LoomLibraries.standard` refuses a `linkValue` too (e8f5171c).
- Source changes for callers: `Loom2D.install()`, `Loom3D.install()` and their view plugins are main-actor, and so are
  `LoomNavigationController`, `LoomDeveloperTools` and `LoomDeveloperCommand`. Changing `LoomLibraries.standard` after it is built traps.
  `LoomHostProfile` and `LoomAssetClient` take `@Sendable` closures.
- LoomUI and LoomUITests build in the Swift 6 language mode with strict memory safety as an error (e674a705, f17b1a41; tools 6.2). `Mutex` and `Atomic` replace `NSLock` and `os_unfair_lock` (83c817f0), corner
  masks and hex strings use spans, and the source hash uses CryptoKit with the same output (d797c0e7). `LoomView.publish` is
  nonisolated (53e6a063).
- A text box shared between views can be recoloured by a theme switch while another queue draws it: its colours, fills and
  images now sit behind a `Mutex`, and one drawing uses one palette (97873ce8, a14f3d96). The corner mask keeps its bitmap context
  alive while its pixels are read (05c4faf2). The wallpaper gradient writes through a `MutableSpan` with the same bytes, and a
  document's huge or infinite duration makes at most 3600 frames instead of trapping (fb2d4b52).
- Shared state of the layers is in `LoomMainState`, which debug builds check for the main thread; the unsafe inventory of LoomUI
  goes from 148 lines to 76, below the 84 that `UnsafeInventoryTests` allowed (77f8a984).
- Source changes for callers: `LoomOverrideWatcher.start(warm:)` takes a `@Sendable` closure, and `LoomSecretField.focus`,
  `LoomMenuLayout.naturalSize` and `AssistantDropTarget.init` are main-actor.
- `AudioLiveStartTests.testPendingStartIsDroppedWhenTheEngineStops` skips when the output was already rendering at `play()` (the start then goes straight to the player and nothing is pending); it failed that way in a full package run (2026-12-20).
- `AudioEngineTests.testUpdateIsAllocationFree` measures three windows and checks the smallest block growth (2026-12-20): the count is process-wide, and in a full package run work left by earlier suites grew it to 713-828 blocks in one window, while the audio target alone stays under the limit at this commit and at 2bd5d6b.
- `LoomMenuPresenter.TopPanel` gets a nonisolated `init(view:size:extra:appear:shown:)` for a given size; the `@MainActor` one (size taken from the view's frame) forwards to it. c763beba had made the only init main-actor, which broke the Mac's Swift 5 caller `LoomMenuOptions.topPanel` (InputDataUI).
- SwiftPM build of every product compiles with the main-actor UI types (2026-12-20): the editor browser and the audio plugin
  read their shared stores inside the initializer (a default argument is evaluated outside its isolation), the menu panel
  content initializer is main-actor, and loomc, loombench and loom2dbench run their AppKit work in `MainActor.assumeIsolated`.
- Platform floor macOS 26 (2026-12-20, the Nanogram app's minimum) so SwiftPM test builds compile like the app.
- Keep UI input callbacks on the main actor (dd792d5), make geometry measurements
  independent of views (98d5321), and preserve synchronous fixture compatibility
  (a277027).
- Keep common palette data immutable and UI-owned work on its actor. Use a
  synchronized reader for active versions and isolate the record shape pool
  (0d0ed51, 99666b8, 58aa882, 3360bbd).
- Initialize GPU pipelines once and synchronize GPU time updates (b391e4f).
  Keep recycled images with the renderer that owns their transaction. A nested
  render from a different view must not inherit its pixels (2e9aa2f).
- Test fixtures opt out of AppKit window transitions without altering the
  display-link clock. Build hostless text keys where they are used. Run developer
  commands on the UI actor (75758f8, 8fe9076, 7ec4436, 88f255e).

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
