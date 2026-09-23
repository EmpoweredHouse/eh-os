# Research basis and limits

Reviewed during the architecture discussion on 2026-09-13. The documents in this bundle synthesize that discussion into proposed requirements. No source proves EHOS has implemented these capabilities; no runtime versions were verified for a specific repository. Re-check current compatibility at M0.

| Source | Relevant evidence | Design implication |
| --- | --- | --- |
| [The BEAM Book — Erik Stenman and contributors](https://blog.stenmans.org/theBeamBook/) | Process/memory model, reduction scheduling, copying and tracing | Use BEAM concurrency and diagnosis; add business attribution, durability and admission explicitly |
| [OTP design principles](https://www.erlang.org/doc/system/design_principles.html) | Applications, behaviours, workers and supervisors | Separate packaging, concurrency and recovery from domain ownership |
| [ERTS garbage collector internals](https://www.erlang.org/doc/apps/erts/garbagecollection.html) | Per-process heap/stack, binary memory and message copying | Avoid unnecessarily large cross-process payloads; monitor actual resource use |
| [OTP processes](https://www.erlang.org/doc/system/ref_man_processes.html) | Processes, messages and signals | Process messaging is a runtime mechanism, not a durable business protocol |
| [OTP trace](https://www.erlang.org/doc/apps/kernel/trace.html) | Runtime tracing facilities | Bounded privileged diagnosis complements semantic instrumentation |
| [Erlang distribution protocol](https://www.erlang.org/doc/apps/erts/erl_dist_protocol.html) | Distribution authentication and security configuration | A connected cluster is not a hostile-extension sandbox |
| [Boundary documentation](https://boundary.hexdocs.pm/Boundary.html) | Exported module boundaries, strict checking, exceptions and limitations | Enforce cooperative architecture in CI; do not assert runtime security containment |
| [OpenTelemetry Erlang instrumentation](https://opentelemetry.io/docs/languages/erlang/instrumentation/) | Spans, attributes and explicit cross-process context propagation | SDK owns semantic spans and propagation; runtime ownership alone is insufficient |
| [Mix releases](https://hexdocs.pm/mix/Mix.Tasks.Release.html) | Release composition, configuration and upgrade considerations | Build selected apps into deployable releases; plan migration-compatible redeployment |
| [Hex publication](https://hex.pm/docs/publish) | Package metadata and published dependency constraints | Independently package apps and test outside the umbrella |
| [Hex private packages](https://hex.pm/docs/private) | Private registry distribution | Registry access is distinct from marketplace governance and billing |
| [Bounded Context — Martin Fowler](https://martinfowler.com/bliki/BoundedContext.html) | Explicit boundaries around domain models and relationships | Preserve separate meanings and authoritative models |
| [Wonderful AI OS](https://www.wonderful.ai/ai-os?scLang=en) | Public capability areas: governance, observability, workflows, building tools, context, models, integrations | Capability checklist only; not evidence of Wonderful's internal architecture |
| [Domain-Driven Design: The Last Explanation You'll Ever Need](https://www.youtube.com/watch?v=o-ym035R1eY) | Video title identified; transcript unavailable | No specific argument in this specification is attributed to the video |

The package names, operation contracts, example entities, completion gates and benchmark thresholds are EHOS design proposals. They are not APIs or measured guarantees from these sources. A video transcript can later refine the DDD rationale without blocking the reference implementation.
