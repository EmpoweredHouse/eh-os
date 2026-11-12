---
status: accepted
date: 2026-11-12
decision-makers: [Emil]
consulted: []
---

# D-173 · The operator runs each periodic pass in a task of its own, so bonny's five-second bound on the periodic list never cuts one short

## Context and problem statement

The operator is built on bonny ([D-55](0055-operator-realises-environments-and-deployments.md)).
For each kind it watches, bonny's `Bonny.ControllerV2` runs two streams: the watch, whose events
it handles one after another, and the periodic list, which it reads again 30 seconds after each
round ends. The periodic list runs each object's pass through `Task.async_stream` with that
function's default timeout of 5 seconds. Bonny 1.5.0, its latest release, takes no option to
change it.

A pass of the operator makes several calls to the API server, each bounded by
`Ehos.Operator.Kube.timeout/0`, 10 seconds. When the API server answers slowly, one pass takes
longer than 5 seconds, and then:

- `Task.async_stream` exits the stream's process, which kills every pass still running in that
  round, in the middle of its calls;
- the stream's supervisor starts it again at once, with no 30-second wait, so the list is read
  again from an API server that is already slow;
- after 20 restarts in 2 minutes that supervisor stops, and the restarts climb to the operator's
  own supervisor, which can end with the operator giving its lease up.

The watch is not affected: it has no such bound.
[#1551](https://github.com/EmpoweredHouse/eh-os/issues/1551) found this while
[D-172](0172-the-operator-ties-an-environment-s-namespace-to-its-object-s-uid-and-deletes-a-namespace-whose-object-is-gone.md)
added one more periodic list, of the environments' namespaces.

## Decision drivers

- A slow API server must not kill a pass in the middle of its calls, nor make the operator list
  every object again in a tight loop.
- The operator keeps its passes bounded: each call has its timeout, and the number of passes that
  run at once has a limit.
- One pass at a time for each object
  ([D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md),
  `Ehos.Operator.OneAtATime`) still holds.
- A standard library is preferred to code of our own: bonny stays, and nothing is copied from it.

## Considered options

1. A change to bonny that takes the periodic list's timeout as an option, and a new release.
2. A controller of the operator's own in place of `Bonny.ControllerV2`, copied from it with the
   timeout set, started by the operator in place of bonny's supervisor.
3. A first step in the operator's pipeline that runs each periodic pass in a task of its own,
   under a supervisor with a limit on its children, and gives bonny's task the pass back before
   bonny's bound.

## Decision outcome

Chosen option: **3, "each periodic pass in a task of its own"**, because it removes the bound's
effect with one small step in the operator's own pipeline, and keeps bonny as it is.

- `Ehos.Operator.Detached`, the first step of `Ehos.Operator.Manager`'s pipeline, takes each
  periodic pass of a controller that acts on one and starts it in a task under
  `Ehos.Operator.Passes`, a `Task.Supervisor`. The task runs the whole pipeline for the pass, then
  publishes its events and runs what the pass registered to run after it, as bonny does.
- The step waits for the task at most 4 seconds, below bonny's 5, then gives bonny's task a halted
  pass back. A pass that ends in time is paced by bonny's list as before, at most one for each
  scheduler at a time. A slower one goes on in its task, and bonny's list moves to the next object.
- Each task is linked to bonny's supervisor of the operator. A replica that loses its lease, or
  stops, stops its passes with that supervisor, so only the leader writes, as before.
- `Ehos.Operator.Passes` has a limit on its children, 20. A pass that finds it full is not run,
  and the next round runs it.
- Every pass of the `:reconcile` kind is detached: the periodic ones, those that a change to what
  the operator made starts through `Ehos.Operator.OwnedController`, and the one that
  `Ehos.Operator.OneAtATime` runs again for an object marked meanwhile. A watch event itself, and
  a periodic pass of a controller that does nothing on one (`OwnedController`), are not detached.

### Consequences

- Good, because a slow API server no longer kills passes in the middle, nor restarts the periodic
  list in a loop, nor can take the operator's lease away through restarts.
- Good, because each pass keeps its own bounds: its calls' timeouts, and `OneAtATime`, which stops
  a second pass over an object while one runs.
- Good, because a pass that ends within 4 seconds, which is every pass while the API server
  answers in time, runs as before: bonny's list paces it, and as many run at once as before.
- Bad, because the periodic list does not wait for a slow pass, so a slow pass can still run when
  the next round reaches its object. `OneAtATime` then marks the object to be passed over again,
  and the pass that holds it runs once more, as for a watch event.
- Bad, because while the API server is slow, the slow passes pile up in their tasks: up to 20 run
  at once, where bonny ran one for each scheduler. An object whose pass outlasts a round is passed
  over again as soon as that pass ends, as `OneAtATime` marked it. Mitigation: the limit bounds the
  load the operator puts on a slow API server, and each slow pass ends within its calls' timeouts.
- Bad, because a full supervisor drops a pass until the next periodic round, a repair that a change
  to what the operator made started included, and the mark of an object `OneAtATime` would run
  again. With more than 20 slow objects, the same ones at the end of a list can wait several
  rounds. Mitigation: it needs an API server slow for many rounds, and each drop is logged.
- Neutral: two rounds' passes over one environment's namespace can overlap, since `OneAtATime`
  holds only EHOS's objects. Taking a namespace down skips one being deleted already, so the cost
  is a second deletion request at most.
- Neutral: bonny's telemetry span for a periodic pass covers only the hand-off. EHOS reads no such
  span.

### Confirmation

- `test/ehos/operator/detached_test.exs`: a periodic pass of a controller that acts on one runs in
  a task of its own and comes back halted; the task runs what the pass registered; a pass slower
  than the wait goes on after the step has given it back; a pass stops with the operator's
  supervisor; a crash is the task's; a full supervisor drops the pass; a watch event and an
  `OwnedController` pass run in place.
- `test/ehos/operator_test.exs`: the operator's tree starts `Ehos.Operator.Passes` before the
  manager.

## Pros and cons of the options

### A change to bonny

- Good, because it fixes the cause where it is, for every user of bonny.
- Bad, because the operator stays exposed until a release, and bonny's releases are far apart:
  1.4.0 in November 2023, 1.5.0 in March 2026.

### A controller of the operator's own

- Good, because the operator controls the periodic list fully: its timeout, its concurrency, its
  wait.
- Bad, because it copies bonny's controller and replaces how the operator starts its supervisor,
  and the copy drifts from bonny with each release.

### Each periodic pass in a task of its own

- Good, because it is small, it is the operator's own code, and it keeps bonny unchanged.
- Bad, because the periodic list stops pacing a slow pass, more passes run at once while the API
  server is slow, and a full supervisor drops a pass until the next round (see Consequences).

## More information

Decided under [#1551](https://github.com/EmpoweredHouse/eh-os/issues/1551), where Emil chose
option 3.

Revisit when bonny takes the periodic list's timeout as an option: the step can then go.
