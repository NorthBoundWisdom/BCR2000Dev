# ControlSurfaceKit integration

The BCR host builds the revision in its [ControlSurfaceKit lock](../../configs/control_surface_kit.lock.json). The dependency manager materializes the committed source under `build/seed/ControlSurfaceKit`. The [package manifest](../../Package.swift) declares the modules used by the host.

| Concern | Shared implementation | BCR host responsibility |
| --- | --- | --- |
| Binding lookup | Ordered control bindings and binding contexts | Physical control IDs, active-page assignments and action targets. [Configuration](../../Sources/BCRSurfaceDomain/SurfaceConfiguration.swift) |
| Connection state | Connection transitions, generations and scope comparisons | Endpoint identity, MIDI route selection and host notifications. [Kernel projection](../../Sources/BCRSurfaceDomain/SurfaceKernelProjection.swift) |
| Feedback delivery | Feedback plans, preflight decisions and receipts | Learned MIDI identity, authorization at send time, transport result and echo bookkeeping. [Feedback runtime](../../Sources/BCRSurfaceDomain/FeedbackRuntime.swift) |
| Scheduling | Ordered feedback queue, coalescing, rate budget and cooldown | BCR scheduling policy, pending MIDI messages, drain timing and actual transport calls. [Feedback scheduler](../../Sources/BCRSurfaceDomain/FeedbackScheduler.swift) |

For the ownership of GUI state and device transactions, see [console ownership](console-state-ownership.md). For shared Agent, robot, chassis and parameter-output contracts, see [SurfacePlugins integration](shared-plugins.md).
