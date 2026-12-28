---
status: accepted
date: 2026-12-28
decision-makers: [Emil]
consulted: []
---

# D-263 · The governance plane mails the platform's administrators when it restarted outside an upgrade, and when it refuses callers in number

## In short

In the penetration test, an attack stopped a console for about 10 minutes, and EHOS told nobody who looks after it. EHOS is also silent when it refuses thousands of connections. With this decision, EHOS sends a mail to the administrators of the platform in both cases. The mail says what occurred, when, and what to look at. EHOS sends at most one mail of each kind in an hour. An upgrade sends none; a restart of the server does. An installation without mail has only a line in its log. If the console does not start again, EHOS cannot send a mail: a check from outside the server must watch for that.

## Context and problem statement

The reports of December 2026 say it twice: a demo installation was down for the 5 minutes of an attack and 4 minutes after it, and a load test got resets for most of its requests, and in both cases no alert fired. EHOS has logs ([D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-244](0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)) that a person must open, and no metrics over time and no alerting ([ROADMAP.md](../ROADMAP.md)).

The governance plane stops in two ways. In an upgrade, Kubernetes makes a new pod, waits until it is ready and asks the old one to stop. In every other case something went wrong or the server restarted: the container runs out of memory, crashes or fails its liveness probe, and Kubernetes starts it again in the same pod; or the pod is evicted and a new one takes its place. Refusals occur in two places: the ingress controller writes a line for each connection it refuses ([D-229](0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)), which the security logs keep, and the governance plane itself refuses connections and requests ([D-262](0262-a-caller-who-has-not-proved-who-it-is-gets-429-past-a-number-of-requests-a-minute-from-one-address-counted-by-the-governance-plane.md)).

## Decision drivers

- A person who looks after the installation learns of both without opening anything.
- An upgrade and the ordinary noise of the internet send nothing.
- An attacker cannot make EHOS fill a mailbox.
- No new component, and no new right in the cluster for the governance plane.

## Considered options

1. The governance plane keeps in its database that it runs, in which pod, and that it was asked to stop; the next start finds a restart outside an upgrade, and mails.
2. The same, with a file in the pod's `/tmp` in place of the database.
3. The operator, which may read pods, watches the restart count and tells the governance plane, which mails.
4. Prometheus and Alertmanager, or another monitoring product, in the installation.
5. Nothing in EHOS: INSTALLING.md tells how to watch it from outside.

## Decision outcome

Chosen option: **1**, with the check from outside of option 5 as advice, because it uses what the governance plane has, and sees a restart in the same pod and an end without a stop, whatever pod comes next.

- **A restart outside an upgrade.** Each server of the governance plane has a row in a table: the name of its pod, when it started, when it was last alive, written each minute, and when it was asked to stop. The last is written first of all when the node is told to stop (`prep_stop/1`), before connections drain, and never when the node ends by itself. After a start, and each minute, a server looks for a row of an earlier server that has its own pod's name, whether it was asked to stop or not, or one of another pod that has no stop and was not alive for 3 minutes. An upgrade leaves neither: its pod is new, and the old one was asked to stop. It writes the line in the log and mails: the console stopped at about this time, and answered again at that one. The row is marked as told once the relay accepted a message; until then the server tries again each minute. One server claims the row in a transaction, so two do not both mail. A server that could not write its own row for a minute writes it first, and looks for others 3 minutes later.
- **Refusals in number.** Each minute, the server adds up what was refused since the last reading, at most an hour back: the connections and requests it refused itself, and the lines of the ingress controller about refused connections, where the installation keeps the security logs. It asks the store for a number for each address, never for a line, as EHOS itself and not for a person, so no audit row is written. It alerts at 1,000 refusals within 5 minutes.
- **The mail** goes to each person who is an administrator of the whole platform, has signed in and is not disabled. It says what occurred and when, how many refusals since the last mail, and the address with the most of them, or that the bound for all addresses together was reached. It says which page of the logs to open. It names no person.
- **At most one mail of each kind in an hour**, for the whole installation: the time of the last one is in the database, and is written once a message was accepted by the relay. The next mail has everything since the last one.
- **A line in the log** at `warning` says the same each time, with or without mail, so an installation that sends its logs to a receiver can alert from there.
- **Not covered:** a console that does not start, or an installation that is unreachable. INSTALLING.md will say how to watch the console's address from outside the server.

### Consequences

- Good, because the attack of the report would have sent a mail a few minutes after the console's return, with the time it was down.
- Good, because an upgrade sends nothing.
- Good, because it needs no component, no right in the cluster and no setting.
- Bad, because EHOS says nothing while the console is down, only after it.
- Bad, because an installation without mail gets no alert, only a line in its log.
- Bad, because a restart of the server by its administrator sends the mail too: the console was down, and EHOS cannot tell why.
- Bad, because the mail cannot say why the console stopped: the governance plane may not read pods. It says which command shows it.
- Bad, because the threshold is a constant: a slow attack under 200 refusals a minute alerts nobody, and a script of the company's own that does not stop sends a mail each hour. An attack that grows within the hour is told in the next mail.
- Bad, because without the security logs the ingress controller's refusals are not counted, and in a flood its lines can come late or be lost, so the number can be too low.
- Bad, because the lines do not tell port 80 from port 443, so 1,000 refusals on port 80 alone send the same mail.
- Bad, because each server writes one row a minute.
- Neutral: the database, the operator and the applications are not watched. This record is about the two cases of the reports, and does not replace monitoring.

### Confirmation

Tests give the watcher the rows of an upgrade, of a restart in the same pod with and without a stop, of a pod that vanished, and of one that is alive, and counts under and over the threshold: one mail to each administrator, or none, and none in the same hour. A Cluster test restarts the governance plane by a rollout and finds no alert. It kills the governance container and finds the line in the log, and fills the ingress controller's bound and finds the number that the watcher reads from the store. It fails if the ingress controller's words for a refusal change.

## Pros and cons of the options

### 1. A row in the database

- Good, because it tells an upgrade from every other restart, and says for how long the console was down.
- Bad, because it is the watched part that tells.

### 2. A file in `/tmp`

- Good, because it needs no table.
- Bad, because an eviction makes a new pod with an empty `/tmp`, and nobody is told.

### 3. The operator watches

- Good, because it runs while the console is down, and can read why the container ended.
- Bad, because the operator reaches neither the mail nor the list of people, and the governance plane would still have to come back to send anything. It adds a message between the two for the reason alone, which one command shows.

### 4. A monitoring product

- Good, because it covers much more than these two cases.
- Bad, because it needs memory that a server of 6 GB does not have to spare, and a person who configures it. ROADMAP.md keeps metrics and alerting as work of its own.

### 5. Nothing in EHOS

- Good, because a check from outside is the one that sees an outage while it lasts.
- Bad, because it sees no refusals and no short restart, and an installation where nobody set it up has no alert at all.

## More information

Decided under [#2840](https://github.com/EmpoweredHouse/eh-os/issues/2840), which has the red team's report. Revisit when EHOS gets metrics and alerting of its own.
