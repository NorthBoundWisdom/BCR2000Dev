# Console ownership

The macOS 14+ console uses Swift 6, SwiftUI and CoreMIDI. The MIDI adapter decodes packets and hands value-type messages to the session. SwiftUI renders state and forwards user intent on the main actor. Swift Package Manager builds the modules, so the surface engine and MIDI codec can be tested independently of a window or a connected device.

`ConsoleViewModel` keeps its existing API and synchronously forwards to `ConsoleDeviceWork`. Work composes the existing runtime and the owners below, forwards observations with weak Combine subscriptions, exposes computed projections and synchronous intent delegates, and dispatches each session event once. It has no device transaction state or retained device Task handle.

| Owner | Actual state and work |
| --- | --- |
| Existing `SurfaceSession`, `ProviderApplication`, `BCRPluginRuntime` | The only canonical surface values, provider/plugin state and runtime epoch/clock. |
| `ConsoleConnectionWork` | Endpoint selection/repair; MIDI initialization, offer and connection Tasks; prompts, declined route, startup nonce/route, observed hardware group and starting/connecting flags. |
| `ConsolePresetBank` | P1–P32 learned-slot files, single-preset import/export and the exclusive recall/store/readback transaction. The session adopts the verified slot mapping and encoder snapshot together. |
| `ConsolePresetWork` | Display read Task/nonce, display profile/name/number evidence, pending number confirmation; alignment Task/nonce/route, dump, preview route/map/configuration, options and the one alignment phase. |
| `ConsoleRecoveryWork` | Restore Task/nonce/route and pending confirmation context; read-only preflight, explicit confirmation, write/readback and restore orchestration. Uses `ConsolePresetReadPort` for the existing read/evidence path; it does not implement another one. |
| `ConsoleRecoveryStore` | The existing bounded restore history, durable restore-point file, protected backups, digest/content validation and map archive directory. Preset and recovery share this store. |
| `ConsoleButtonFeedbackWork` | Agent LED semantic/level cache, blink preference and the one blink Task; the original Agent intents and the same Mock host/backend references. |
| `ConsolePresentationState` | Existing UI selection, notices, visible panels, display, press/activity/transient timers and coalesced frame. No device output authorization. |
| `ConsoleSurfaceIntents` | Mechanical surface/configuration/file-panel intents and the pre-existing migration markers, using the same session/files/presentation. No tasks, scheduler or second business value. |

`ConsoleDeviceContext` is immutable references, not a state owner. `ConsolePresetOperationGate` has only the existing BCL exclusivity ID/route: no Task, phase, business value, retry or timeout. Preset holds recovery weakly; recovery holds only the preset read port; connection uses task/read ports. Closures from preset/recovery back to connection and every observation/host callback are weak. No deinit behavior or automatic cancellation/output was added.

Connection takes the **actual** old display, alignment and restore handles. It cancels the old display read and awaits all three before reading or writing. When all three are nil, confirmed write remains synchronous and creates no Task. The facade's background-work list concatenates the actual owner handles and the existing presentation frame; blink, display hold and notice timers remain excluded. Old task completion checks its owning nonce before clearing its handle; the shared gate is cleared only for the same operation ID. Session changes invalidate preset, recovery and connection work synchronously before the same 16 ms frame scheduling. All clocks, sleeps, errors, permissions, transfer animation and send APIs remain the original ones.
