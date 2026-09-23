# Roadmap

**Status: proposed, not started.** Stages are ordered by what each one needs from the one before, not
by a calendar. A stage ends when its "done when" is true and there is evidence for it, per
[TESTING.md](TESTING.md). A stage that takes longer than hoped is information, not failure.

This plan serves [ARCHITECTURE.md](ARCHITECTURE.md). Why things are shaped the way they are is in
[ADR.md](ADR.md); this file only says what gets built when.

## Where we start

We do not start from zero. `pns_prototype` is a working conformance engine: the contract language
with its compile gates, the event log written in the same transaction as the state change, the
conformance report, the engine version on the report, a dashboard, and a package that can be
published. It carries four contracts, three of them from a real engagement.

It is built, but it is not proven. Its own tests check what its author expected, and the first
end-to-end demo on seeded data found two defects that hundreds of tests had not. It has never run on
a real client's log, and no process owner has corrected its examples yet. It was also built as a
standalone project, not as a part of a larger system.

EHOS, the platform around it, does not exist at all.

So the order is: first make the engine trustworthy and ready to be plugged in, then wrap it in an
application template that builds a deployable image, then build the platform that image will be
deployed onto, starting with the parts every later piece depends on. Nothing is deployed until EHOS
exists to deploy it.

## Three things from the first commit

These cannot be added later across repositories that already have data in them, so they exist from
the start of every stage:

- a correlation identifier that follows one piece of business work across applications,
- an event log that is only ever appended to,
- a clear split between generated code and code written by hand.

---

## Stage 1 · Prove the engine

**What it is for.** To know that when the report says "broken in 1 of 40 runs", that is true, and
when it says "all fine", that is true too.

- Hard tests of the engine, written against the behaviour the architecture promises rather than
  against what the code happens to do: every conformance outcome, every failure mode, old runs judged
  by the rule in force at the time, a dependency that was down, work still waiting.
- Tests that try to break it: malformed logs, volume, clock edges, contracts that change mid-period.
- Run it on a realistic log and count false alarms. A report that opens on noise is not read twice.
- Push what is unpushed and get CI green from a clean build.

**Done when** someone who did not write the engine can trust its report, and we can say what its
false-alarm rate is on a realistic log.

**Not yet:** new features in the engine.

## Stage 2 · Reshape the prototype so it can be integrated

**What it is for.** To turn a standalone prototype into a library that lives inside a client's
application and talks to EHOS through clear, stable edges.

- Separate the engine from the example applications that grew around it.
- Decide exactly what the engine exposes to the platform: the conformance result as data, the
  specifications with their digests, the declared commands that permissions will come from.
- Replace the provisional login with a seam that the EHOS identity will plug into later.
- Correlation across the application boundary, not only inside one application.
- Adapt it to the decisions already taken in the architecture, where the prototype and the
  architecture disagree. The architecture wins.

**Done when** the engine is a dependency with a documented surface, and nothing in it assumes the
example applications it grew up next to.

**Not yet:** anything that needs the platform to exist.

## Stage 3 · Application template

**What it is for.** To give every future client application the same starting point, so that the
first real one is not also the one where the structure gets invented.

- A template project with the engine as a dependency and one example contract, producing a report
  out of the box.
- The generated/hand-written split and the process boundaries already laid out, so a new process is
  added in the right place by default.
- CI in the template: the contract gates, the tests and the formatting check run on every change.
- A Docker image as the build output. The image is the artifact that will later be deployed and
  promoted by its digest, so it is built the same way from the start.
- An `ehos.yaml` stub stating what the application will need. Nothing reads it yet; it is there so
  the shape is set before EHOS exists.

**Done when** someone outside the team can create a new application from the template, add a
contract, see CI pass and get a runnable image, without asking us.

**Not yet:** deploying the image anywhere. That needs EHOS first.

---

## Stage 4 · Start EHOS: identity and shared services

**What it is for.** To lay the foundation every other part of EHOS stands on. Almost everything later
begins with the question "who is asking?", so that is answered first.

- The EHOS project itself: its repository, its own database, its own lifecycle, separate from any
  client's application.
- **Identity.** People and agents sign in. Applications and deployments have their own identities
  that never sign in. An application checks a caller's credential locally, without asking EHOS on
  every request. A person can hold more than one identity and choose which to act as.
- **Shared services, thought through before built.** Which services the platform provides and in
  which of three ways: bound to a workload per environment (database, storage), used through a grant
  (identity, secrets, the stream, models), or joined by an open standard (telemetry). Decide which of
  them v1 needs and which only need a seam for now.
- Secrets held by name and scope, never by value in a repository.

**Done when** a person and an application can each prove who they are, and an application built
from the template accepts one and refuses the other according to a grant.

**Not yet:** environments, deployments, a second application.

## Stage 5 · `ehosctl`

**What it is for.** To give developers and operators one way in, before there is anything visual.

- A skeleton of the CLI over the EHOS API: `login`, `identities`, calling a declared command of an
  application, with the same authorization as any other surface.
- `ehos.yaml` read and validated: what a workload needs, stated as intent.
- `verify`: the project checks itself against its own contract.
- The words the CLI prints are the product's words from now on: terminology is set here, not in a
  console later.

**Done when** a developer can sign in, see their identities and call a command on a running
application from the terminal, and a refusal is recorded as carefully as a success.

**Not yet:** deploying anything through it.

## Stage 6 · Environments and the first deployment

**What it is for.** To run the template's image somewhere real, and to try a change without touching
production.

- The first deployment: an image built by the template's CI, started by EHOS, with its identity,
  database and secrets given to it rather than configured by hand.
- Production and ephemeral environments, each with its own data, credentials and space for facts.
- Needs from `ehos.yaml` bound to something real per environment.
- A candidate starts in an ephemeral environment and comes back as a link. Production is reached by
  promoting that same artifact, with the process owner's approval recorded.

**Done when** a developer can create an environment with one command, try a change there and promote
it, and nothing in the test environment could have reached production.

---

## After that, in rough order

Less certain, and each will be planned properly when the stage before it is done.

- **A second application.** Facts crossing between applications, delivered at least once and
  accepted once. This is the first real test of whether the contract language generalises.
- **Safe change.** Before deploying, see what a change breaks in applications that depend on it,
  and approve any widening of permissions separately. This is also where EHOS can tell the engine
  which processes should have started, so that "nothing ever happened" becomes detectable.
- **Running without us.** Applications keep working when EHOS is down. A partner can install and
  onboard a client without us on the call.
- **Only when a pilot asks for it:** agents with their own grants, the compliance list of what is
  and is not enforced, a console, reusing a process at a second company.

## What would make us stop and rethink

- A process owner corrects none of the examples in a workshop: the contract has no authority behind it.
- The first report on a real log is mostly false alarms: the core signal does not hold.
- The engine cannot be integrated without the platform reading the client's database: the boundary
  between them is wrong.
- A second application cannot be expressed without extending the contract language twice.
- A partner cannot install EHOS without us: the delivery model does not work.
