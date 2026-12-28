---
status: accepted
date: 2026-12-25
decision-makers: [Emil]
consulted: [D-55, D-77, D-115, D-199, D-225, D-241, D-244, D-245, D-252]
---

# D-264 · The API server writes who changed the cluster to a file of its own, without any content, and EHOS's collector keeps a fixed set of its fields in the security tenant

Amends [D-244](0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md): the security tenant also holds the API server's audit log. Amends
[D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md):
an installation keeps the cluster's audit log.

## In short

A person with access to the server can change the cluster directly, past EHOS. Today nothing
records that. After this decision, the server writes one line for each such act. The line says who
did it, what they did, to which object and when. It never holds the value of a stored password. There
are also lines for each read of such a value and each command run inside an application. EHOS adds
these lines to the security logs, which only the administrator reads. A new server has this from its
first boot. On a server that runs, an administrator adds it by hand, and restarts Kubernetes once.
Later, `ehosctl upgrade` will do this after it asks.

## Context and problem statement

[D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)
names the API server's audit log as evidence.
[D-55](0055-operator-realises-environments-and-deployments.md) and
[D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)
say that writes a compromised governance plane makes to EHOS's objects show only there. No
installation keeps one ([#561](https://github.com/EmpoweredHouse/eh-os/issues/561)): k3s turns
auditing on only when it gets a policy, and neither `deploy/tofu/cloud-init/k3s.yaml.tftpl` nor
`deploy/k3d/ehos.yaml` gives it one. `ehosctl` gives each installation administrator a certificate
with a name of their own ([D-199](0199-each-installation-administrator-reaches-the-server-with-an-ssh-key-of-their-own-and-the-cluster-with-a-certificate-of-their-own-that-lasts-hours-and-k3s-s-admin-file-never-leaves-the-server.md)),
so the log can name the person.

Three things had to be chosen: what the policy records, where the log is written, and what leaves
the server. An audit log at its fuller levels holds the body of each request, so a Secret's value.
Even its smallest level, `Metadata`, holds the request's URL, and the URL of a `kubectl exec` holds
the whole command, its arguments among them.

## Decision drivers

1. **No value of a Secret that a request or an answer carries in its body is ever in the file**,
   whatever a later change of the collector does. A value that a person types into a command is in the
   command's URL, which driver 2 covers.
2. **A command's arguments do not leave the server**, as with sudo (D-225, D-245).
3. **A person's act through `kubectl` is found by the person's name**, and so is what a stolen
   credential of EHOS's own does to EHOS's kinds, Secrets, role bindings and namespaces.
4. **Bounded disk, and no new pod**, on a minimum server whose memory reservations are nearly full
   (D-241).
5. **A mistake in the policy makes noise, not a gap.**
6. An existing server can get it without being made again (D-77).

## Considered options

What is recorded:

1. **Every write, every request for a Secret or into a pod, and everything a person does, at
   `Metadata`.** The known noise is named and left out.
2. **Only the writes the plan names**: EHOS's kinds, Secrets, role bindings and namespaces.
3. **Bodies too** (`Request`) for role bindings and EHOS's kinds, `Metadata` for the rest.

Where it is written:

- a. **A file in a directory of its own**, which the API server rotates.
- b. **The API server's standard output**, which rsyslog already copies to D-245's file.
- c. **A webhook** from the API server to EHOS's collector.

## Decision outcome

Chosen options: **1 and a**. Option 2 misses the ways around itself: a new Deployment, a
ClusterRoleBinding, or a shell in a database's pod.

- **The policy.** `Metadata` is the only level it uses, so no line has a request's or an answer's
  body. The first rule that matches a request decides. In order:
  1. Every create, update and patch of a Secret, whoever sends it, **as it arrives and with no line for
     its answer**. A refusal can quote the value: a patch of a Secret with a value that is not valid
     base64, or not text, is refused with a message that holds it, and `Metadata` keeps that message.
     One that is refused before its content is read, as with no valid credential, has a line for that.
  2. Every other request for a Secret, a read or a delete, and every request for a service account's
     token, whoever sends it. A watch has a line when it opens and one when it ends.
  3. Every `exec`, `attach`, `port-forward`, `proxy`, pod log and ephemeral container, whoever sends
     it, with a line when it opens and one when it ends.
  4. Nothing for what the cluster's own components, nodes and service accounts write all the time:
     leases, events, token and access reviews, and the status of objects in the API groups the policy
     lists. EHOS's kinds are not in that list, so their status is recorded. So is a write to a
     namespace's status, and a service account's to a pod's, which can change their labels.
  5. Every other write, whoever sends it.
  6. Nothing for the other reads of those same components, nodes and service accounts, and for health
     checks and API discovery.
  7. Everything else, which is what a person does.

  The components are named one by one. A component k3s adds later is recorded as a person would be:
  noise, not a gap (driver 5). The user the rules see is the one who signed in, not one they
  impersonate.
- **The file.** `/var/log/ehos-apiserver/audit.log`, one JSON object a line, in a directory of root's.
  Not in `/var/log/ehos`: `syslog` owns that one and could swap the file for a link that the API
  server then writes through as root. The API server makes its log readable by root alone, but keeps
  the mode of a file that is there, at each rotation too. So D-245's `/etc/tmpfiles.d/ehos.conf`
  also makes the directory, `0750`, and an empty `audit.log`, `0640`, both `root:root`, before k3s
  starts. EHOS's collector reads it through the group `root` it already has.
- **Its size.** At most 10 MB a file and 24 older files: 250 MB. An older file goes 8 days after its
  rotation. The API server rotates by size alone, so many small files, not a few large ones, keep a
  line from staying much longer: about 10 days at the idle rate below. The API server waits for the
  write of a line, and answers also when the write fails.
- **What EHOS's collector does.** It mounts the directory read-only, a hostPath with no type, as D-245
  does, and reads `audit.log` and the rotated `audit-*.log` with a receiver of its own into a pipeline
  of its own, `logs/apiserver`. The lines go to the security tenant's store and queues.
  - It builds each record from **a fixed list of fields**: the time, the stage, the audit ID, the user
    and their groups, the impersonated user, the ID of the certificate or token, the verb, the object
    (group, resource, subresource, namespace, name), the path, the source addresses, the client's
    name, the answer's code and reason, and whether and why authorization allowed it. A field not on
    the list is dropped, the answer's message among them, which can quote what was sent.
    The ID gets a name that the credential redaction (D-93) does not delete.
  - It cuts the URL's query, and what follows `/proxy` in a path, which is the address inside an
    application. For an `exec`, it keeps the program, up to the first character that is not
    a letter, a digit or one of `._/-`.
  - A line that is not such an object loses its text and is marked `ehos.unparsed` (D-245).
  - It drops the database operator's creates of a role binding that are answered with 409, a conflict.
    That operator tries to create one that exists at each of its rounds.
  - The text of a line is its user, verb, object and code, so the console shows it and a search for a
    person finds it.
- **Who reads it.** Whoever reads the security logs (D-244): the administrator alone.
- **The local and CI cluster** gets the same policy and flags from `deploy/k3d/ehos.yaml`, and a test
  holds the two policies equal. k3d writes files into a node before k3s starts, with the mode `0644`:
  one of them is the `audit.log`, with one empty line, which the collector skips.
- **An existing server.** `ehosctl` does not do this yet:
  [ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810) holds it, and until then a
  person does the steps in `docs/INSTALLING.md`. Once EHOS itself is upgraded, `ehosctl install` and `upgrade` look at the
  server over SSH for the files that are EHOS's alone: D-245's three, the policy, and the flags, in
  k3s's configuration or in a drop-in of EHOS's. Where one is missing or older, `ehosctl` says what it
  will do and asks, and `--yes` answers. It then writes the files, checks that rsyslog runs, makes the
  directories, and restarts k3s only if the policy or the flags changed. The drop-in adds to
  `kube-apiserver-arg` with `+`, so it keeps the flags of D-241. The Kubernetes API is away for some
  seconds.
  - `ehosctl` does not undo by itself. If k3s does not come back, it says which file to remove and
    which command to run, as `--switch-traefik` does. D-199 dropped a process on the server that undid
    itself, since each fix to it opened new states that could fail.
  - SSH needs the state's passphrase, which `upgrade` does not need today. Without it, `upgrade` still
    upgrades EHOS and says what the server lacks. `docs/INSTALLING.md` has the same steps by hand.

### Consequences

- Good, because a person's act past EHOS names the person, and a write by EHOS's own credentials shows
  outside EHOS's own record.
- Good, because the policy, not the collector, keeps the values of Secrets out: it writes no body, and no
  answer to a change of a Secret.
- Good, because it costs no pod and no image.
- Bad, because the log says that a role binding or a Secret changed, not what it became. Mitigation:
  EHOS's record has what was changed through it. `Request` for role bindings alone would show a
  forged one's content, and can be added later without changing the rest.
- Bad, because a request's content is lost, so `exec` shows the program and not what a shell then ran.
- Bad, because the address is the server's own for a person who comes through the SSH tunnel, as
  `ehosctl` has them do. D-245's SSH lines have the address, but the tunnel can have been opened hours
  before.
- Bad, because an act with k3s's own admin file is `system:admin`, not a person. Every administrator
  signs in to the server as `ubuntu`, so sudo's line names nobody either, only the key in the SSH line
  does. A server that still has the shared key hands that file out (D-199). Mitigation: move each
  administrator to a certificate of their own.
- Bad, because a stolen token of a service account leaves nothing when it only reads what is not a
  Secret, or writes a lease, an event or a listed status. A person who signs a certificate under a
  component's name hides the same.
- Bad, because what never passes the API server is not there: root with the container runtime or with
  k3s's datastore. A file put in k3s's directory of manifests shows under a component's name.
- Bad, because the client chooses its own name and can add source addresses. They are hints, not proof.
- Bad, because the line of a changed Secret does not say whether the change was allowed or succeeded, nor
  whom the person impersonated, and a create's line names the namespace and not the Secret. Two later
  acts can show it: a read of the Secret, or EHOS's own record. A line that may hold the value would break
  driver 1.
- Bad, because the refusal of a change to another object is in the file with its message, which can quote
  what was sent: a password that a person puts in a Deployment in place of a Secret, for example. The
  collector drops the message, so it does not leave the server.
- Bad, because a person with root can change the policy, stop the log, or empty or delete the file. The
  API server makes a deleted one again for root alone, so the collector reads nothing until the next
  boot makes it `0640`. The lines already sent stay in the store, and off the server from phase 3 of the plan.
- Bad, because the file on the server has the arguments of `exec` commands, about 10 days on a quiet server. Only root
  and the group `root` read it.
- Bad, because the file grows with what the cluster does, and no real installation was measured. On the
  developers' idle cluster, whose database operator could not reach its databases, it would be about
  130 MB a day: 125 MB are that operator's 409s, and 5 MB, some 5,500 lines, all the rest. The 250 MB
  then hold two days, which is also how long the collector can be down. The API server's added memory
  was not measured.
- Bad, because these lines share the security store and queue with the access log, so a stranger's flood
  of requests can push them out (D-244, D-245). Mitigation: the file on the server, and phase 3.
- Bad, because an upgrade can now restart k3s, once for this release and once for each later change of the
  policy, and needs SSH. Nothing deploys while the API is away.
- Bad, because a line holds the request's whole URL, so whoever reaches the API server can fill the
  250 MB in less than a second. A line that the collector did not read yet is then lost. The review of
  the pull request found this after the decision was accepted; [#2938](https://github.com/EmpoweredHouse/eh-os/issues/2938)
  holds it. A refused request for a name of hundreds of thousands of characters can make a line longer
  than a file, which the API server does not write.
- Bad, because a full disk loses lines, and the API server goes on without them.
- Bad, because nothing says when the lines stop, as with D-245's
  ([#2844](https://github.com/EmpoweredHouse/eh-os/issues/2844)).

### Confirmation

To be written with the code, tests first:

- `test/cluster/telemetry_test.exs`: a write by `kubectl` with a certificate of its own is found in the
  security tenant under the certificate's name, and in no other tenant. A Secret's value and an `exec`'s
  argument are in no field.
- A CI test beside `server_logs_test.exs`: the k3s release the servers run, with the rendered first-boot
  document's policy, flags and file. A Secret is created, updated, patched and applied, and refused for a
  wrong type, a wrong encoding, an unknown field and an immutable one: no value is in the file. A rotation
  keeps the mode `0640`. The chart's own pipeline in the pinned collector finds each line of both files
  once, passes on no argument and no field outside the list, and **each field on the list arrives**.
- `tofu_test.exs`: the first-boot document has the policy, the flags and the directory before k3s starts.
  The local cluster's policy and `docs/INSTALLING.md`'s are the same, and AWS's limit of 16 KB for the
  document holds.
- The chart's `telemetry_security_test.yaml`: the mount is read-only and EHOS's collector's alone, and the
  pipeline sends only to the security tenant and the destination.
- In ehos-tools, for `ehosctl`: a server with nothing, with part of it and with all of it; a second run
  changes nothing and restarts nothing; no passphrase; and a k3s that does not come back.
- On a real server, the plan's closing run (phase 4): an action through `kubectl` names its person, and the pods
  of a server that `ehosctl upgrade` changed kept running.

## Pros and cons of the options

### Only the writes the plan names

- Good, because it is the smallest log.
- Bad, because a gap is silent: a kind nobody listed is not there, and nothing shows it is missing.

### Bodies too, for role bindings and EHOS's kinds

- Good, because the log shows what a role binding became.
- Bad, because EHOS's kinds and annotations hold whatever a person puts there, and a later kind added
  to the rule by mistake would write Secrets to the disk.

### The API server's standard output

- Good, because an existing D-245 server needs no new mount or file.
- Bad, because rsyslog cuts a line at 8 KB, which leaves broken JSON; the journal limits a service's rate
  and drops the rest; and `/var/log/syslog` gets a second copy.

### A webhook to the collector

- Good, because no file is on the server.
- Bad, because the collector has no receiver for it that is stable, the API server must reach a pod and
  hold its credential, and lines are lost while the collector is down.

## More information

Decided under [#561](https://github.com/EmpoweredHouse/eh-os/issues/561), step 2.3 of
[logs and audit as evidence](../plans/logs-and-audit-as-evidence.md), and accepted by the user on
25 December 2026.

Tried on 25 December 2026 in containers of `rancher/k3s:v1.37.1-k3s1`. A first draft kept the answers to
changes of Secrets, and three refused patches put a value, or the Secret's type, in the file. With the policy
above, a create, a second create of the same name and those three patches left none. The arguments of an
`exec` were in its URL. An `audit.log` made `0640` before the start stayed `0640`, and so did the file after a
rotation. A draft of the pipeline in the pinned collector 0.162.0 read both files, 1,580 records, and passed on
none of the words the trial had put in arguments, query strings, unknown fields and answers' messages.

The red team ran on 25 December 2026, one round. It found that a refused change can quote a Secret's value, which
the first draft kept. It also moved the leases and events of people into the log, made
the files smaller, narrowed what the collector drops, took the automatic undo out of the upgrade, and added
the test that each field arrives, the tests of the upgrade and nine of the costs above.

The counts are `apiserver_request_total` of the developers' local cluster over 6.5 idle hours, at the
944 bytes a line had in the trial.
