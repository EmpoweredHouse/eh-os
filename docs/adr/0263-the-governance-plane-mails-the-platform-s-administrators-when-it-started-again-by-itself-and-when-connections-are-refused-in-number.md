---
status: proposed
date: 2026-12-25
decision-makers: []
consulted: []
---

# D-263 · The governance plane mails the platform's administrators when it started again by itself, and when connections are refused in number

## In short

In the penetration test, an attack stopped a console for about 10 minutes, and EHOS told nobody who looks after it. EHOS is also silent when it refuses thousands of connections. With this decision, EHOS sends a mail to the administrators of the platform in both cases. The mail says what occurred, when, and what to look at. EHOS sends at most one mail of each kind in an hour. An installation without mail has only a line in its log. If the console does not start at all, EHOS cannot send a mail: a check from outside the server must watch for that.

## Context and problem statement

The reports of December 2026 say it twice: the console of one demo installation was down for the 5 minutes of an attack and 4 minutes after it, and a load test got resets for most of its requests, and in both cases no alert fired. EHOS has logs ([D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-244](0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)) that a person must open, and no metrics over time and no alerting ([ROADMAP.md](../ROADMAP.md)).

Kubernetes starts a container again in the same pod when it ends: when it runs out of memory, crashes, or fails its liveness probe. An upgrade makes a new pod instead. Refusals occur in two places: the ingress controller writes a line for each connection it refuses ([D-229](0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)), which the security logs keep, and the governance plane refuses connections and requests itself ([D-262](0262-ehos-bounds-the-connections-and-the-requests-of-one-address-and-answers-429-to-a-caller-who-has-not-proved-who-it-is.md)).

## Decision drivers

- A person who looks after the installation learns of both without opening anything.
- An upgrade, a restart that an administrator asked for, and the ordinary noise of the internet send nothing.
- An attacker cannot make EHOS fill a mailbox.
- No new component, and no new right in the cluster for the governance plane.

## Considered options

1. The governance plane finds both itself, and mails the platform's administrators.
2. The operator watches the governance pod and the counts, and tells the governance plane or a mail relay.
3. Prometheus and Alertmanager, or another monitoring product, in the installation.
4. Nothing in EHOS: INSTALLING.md tells how to watch it from outside.

## Decision outcome

Chosen option: **1**, with the check from outside of option 4 as advice, because it uses what the governance plane has: the mail ([D-36](0036-mail-over-verified-smtp.md)), the administrators and the logs.

- **A restart.** When it starts, the server looks for a file of its own in `/tmp`, and then writes it. `/tmp` is a volume of the pod: it stays when the container starts again, and is new in a new pod. So a file that is there means that this pod's server ended without an upgrade. A restart of the whole server computer counts too.
- **Refusals in number.** Each minute the server adds up the last 5 minutes: the connections and requests it refused itself, and the lines of the ingress controller about refused connections, read from the security logs where the installation keeps them. It alerts at 1,000 refusals in 5 minutes, or at the first refusal by the ingress controller's bound for all addresses together, which means that new people are refused.
- **The mail** goes to each person who is an administrator of the whole platform, has signed in and is not disabled. It says what occurred and when, the number of refusals and the address with the most of them, and links the page of the logs. It names no person.
- **At most one mail of each kind in an hour.** The file in `/tmp` keeps the time of the last mail and the number of restarts since, so a server that restarts again and again sends one mail an hour, and the next one says how many restarts there were.
- **A line in the log** at `warning` says the same each time, with or without mail, so an installation that sends its logs to a receiver can alert from there.
- **Not covered:** a server that does not start, or an installation that is unreachable. INSTALLING.md will say to watch `https://<host>/people/log-in` from outside the server, and how.

### Consequences

- Good, because the attack of the report would have sent a mail within a minute of the console's return.
- Good, because it needs no component, no new right and no setting.
- Bad, because EHOS says nothing while the console is down, only after it. Only a check from outside the server says it at that time.
- Bad, because an installation without mail gets no alert, only a line in its log.
- Bad, because the thresholds are constants: a small attack under 200 refusals a minute alerts nobody, and a script of the company's own that does not stop can send a mail each hour.
- Bad, because without the security logs, the ingress controller's refusals are not counted.
- Neutral: the database, the operator and the applications are not watched. This record is about the two cases of the reports, and does not replace monitoring.

### Confirmation

A test starts the watcher with a directory that holds the file, and one without it, and expects one mail to each administrator and none; a second start within the hour sends none and is counted in the next mail. Tests feed counts and lines of the ingress controller under and over the threshold. On the built image, the container is stopped by its memory limit, and its log then holds the warning.

## Pros and cons of the options

### 1. The governance plane mails

- Good, because everything it needs is there.
- Bad, because it is the watched part that tells.

### 2. The operator watches

- Good, because it runs while the console is down, and can read why the container ended.
- Bad, because the operator has no mail and no list of people, by design: giving it the relay's password and the administrators' addresses widens what a compromise of the operator gives. While the console is down, it could not learn who the administrators are.

### 3. A monitoring product

- Good, because it covers much more than these two cases.
- Bad, because it needs memory that a server of 6 GB does not have to spare, and a person who configures it. ROADMAP.md keeps metrics and alerting as work of its own.

### 4. Nothing in EHOS

- Good, because a check from outside is the one that sees an outage while it lasts.
- Bad, because it sees no refusals and no short restart, and an installation that nobody set up has no alert at all.

## More information

Decided under [#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840). Revisit when EHOS gets metrics and alerting of its own.
