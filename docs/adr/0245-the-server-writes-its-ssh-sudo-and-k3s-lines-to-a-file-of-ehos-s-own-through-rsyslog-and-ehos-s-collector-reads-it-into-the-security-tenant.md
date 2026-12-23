---
status: accepted
date: 2026-12-23
decision-makers: [Emil]
consulted: [D-77, D-93, D-96, D-225, D-238, D-244, D-246, "the red team of the earlier draft"]
---

# D-245 · The server writes its SSH, sudo and k3s lines to a file of EHOS's own through rsyslog, and EHOS's collector reads it into the security tenant

Amends [D-244](0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md): the security tenant also holds the server's own lines, which are no pod's.

## In short

After a break-in, the company must know who logged into the server over SSH, who used sudo, and
what k3s did. The server keeps these lines in its system journal, which the log collector cannot
read. After this decision, the server copies the three kinds of lines into one file of EHOS's own,
with a program that Ubuntu already runs. EHOS's own log collector reads that file as it reads every
other file, and sends the lines to the security logs. Before a line leaves, the collector removes
the arguments of a sudo command, which can hold a password. EHOS builds no image of its own for
this.

## Context and problem statement

[D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)
names "the server's own logs: SSH, sudo and k3s" as evidence. On an EHOS server, Canonical's
Ubuntu 24.04 image on every provider (`deploy/tofu/*/main.tf`) with k3s as a systemd unit, all
three are in systemd's journal: `ssh.service`, the identifier `sudo`, and `k3s.service`. The
collector reads only files under `/var/log/pods`
([D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)).

The collector's `journald` receiver runs `journalctl` as a child process, and the contrib image,
built `FROM scratch`, has none. An earlier draft of this record chose an image of EHOS's own with
`journalctl`. Its red team showed what that costs: a build, scan and pin chain for a binary EHOS
does not rebuild, a shell in the collector, journal fields such as `_CMDLINE` that carry sudo's
whole command line past a redaction by key, a hostPath that stops the collector where the journal
is missing, and no test of the real pipeline end to end
([the report](https://github.com/EmpoweredHouse/eh-os/issues/2313)). The user chose the file
instead, on 17 December 2026.

[D-246](0246-ehos-s-own-lines-have-a-log-collector-of-their-own-on-each-node-and-the-applications-share-theirs-with-no-limit-per-workload.md)
gives EHOS's own lines a collector of their own on each node, which no workload reaches; since
[D-244](0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)
it also reads the security tenant's files.

## Decision drivers

- The collector's image stays the contrib project's, pinned by digest; EHOS builds and scans no
  image for it.
- The collector keeps its rights: user 10001, no capability, the node's files read-only (D-96).
- A sudo command's arguments never leave the server (D-225), whatever field carries them.
- A server where the file is missing, as k3d's node, costs nothing but the lines: collection
  goes on.
- A test follows a line from the node's file to the security tenant, with its arguments removed.

## Considered options

1. **A file of EHOS's own that rsyslog writes**, read by EHOS's collector.
2. **An image of EHOS's own** with `journalctl` beside the contrib binary (the earlier draft).
3. **A small container beside EHOS's collector** that runs `journalctl -f` and prints to its
   standard output, which the collector reads from `/var/log/pods`.
4. **The host's own `journalctl`, through the receiver's `root_path`**, which needs `chroot` and
   so root.
5. **Ubuntu's own `/var/log/auth.log` and `/var/log/syslog`**, as rsyslog writes them today.

## Decision outcome

Chosen option: **"A file of EHOS's own that rsyslog writes"**, decided by the user on
17 December 2026.

- **On the server.** Cloud-init (D-77) writes three files. Then, at the start of the step that
  installs k3s, it runs `systemd-tmpfiles --create` on the first and restarts rsyslog, so a failure
  stops the first boot with an error, and no pod's mount makes the directory first:
  - `/etc/tmpfiles.d/ehos.conf` makes `/var/log/ehos`, owned by `syslog`, group `root`, mode
    `2750`. Ubuntu's rsyslog gives up root for the user `syslog` at its start, so in a directory of
    root's it writes nothing and reports nothing. The set-group-ID bit gives each file the group
    `root`, which `syslog` could not give it.
  - `/etc/rsyslog.d/40-ehos.conf` writes the lines of the programs `sshd`, `sshd-session`, `sudo`
    and `k3s` to `/var/log/ehos/node.log`, mode `0640`, one JSON object a line: the time, the host,
    the program, its process, the severity and the message, and no other field. rsyslog takes them
    from the journal as Ubuntu sets it up. `sshd-session` is what OpenSSH 9.8 and later name a
    session's process; Ubuntu 24.04 has 9.6.
  - `/etc/logrotate.d/ehos` rotates the file daily, keeps 7, and compresses a file only at the
    rotation after its own, as Ubuntu's own logs are, so the collector reads a rotated file to its
    end.
- **What EHOS's collector reads.** Its DaemonSet mounts the node's `/var/log/ehos` read-only, a
  hostPath with no type, so a node without it gets an empty directory and the collector starts.
  Its pods keep user 10001 and the group 0 they already have to read the pods' files (#425), and
  gain no right else. A receiver `file_log/node` reads `node.log` and `node.log.1`, with its offsets
  in the collector's `file_storage` and `start_at: beginning`, as the pods' files are (#430).
- **Where it goes.** A pipeline of its own, `logs/node`, with the memory limit, the retry and the
  hand-off to the exporters' queues that the other pipelines have. It cuts sudo's lines first, then
  runs the parsing, the bounds of D-252 and the credential redaction that every line gets, then
  sets `ehos.source: security` and `k8s.node.name` on the resource. It sends to the security
  tenant's exporter, whose stream fields gain `k8s.node.name`, and to the destination's security
  queue. It has no filter by namespace, which would drop its lines, and looks no pod up. The console
  shows the node's name where a pod's line shows its pod.
- **What it cuts from sudo's lines.** The receiver parses the line's JSON and takes its time. A line
  that is not the rule's JSON loses its text and is marked `ehos.unparsed`, and so does a line of
  sudo's own JSON format, which a server's sudoers can turn on, so nothing passes uncut. rsyslog writes only the fields above, so no journal field such as `_CMDLINE` reaches the
  collector. In sudo's message, three things can hold an argument:
  - the variables a person sets for the command, `ENV=...`, which are removed whole, to the end of
    the line when no command follows, except the word after a `; COMMAND=` with a
    space before it in a value (Consequences);
  - what follows the command's path: `COMMAND=/usr/bin/psql -c ...` keeps `COMMAND=/usr/bin/psql`.
    The cut takes the first `COMMAND=` after `USER=`, where sudo writes it, so a working directory
    with `COMMAND=` in its name does not stand for the command;
  - the lines sudo adds for a command past about 1000 characters,
    `ubuntu : (command continued) ...`, which keep that mark and nothing after it, also inside
    rsyslog's `message repeated 2 times: [...]`. The mark counts only right after the user's name.
- **An existing server.** Cloud-init runs once, so `docs/INSTALLING.md` gives the steps that add the
  three files to a running server by hand, how to check them and how to undo them, as it does for
  k3s's memory reserve (D-241). Step 2.3 of the plan, whose `ehosctl` upgrade changes the server for
  the audit log, writes the same files. A server where neither was done sends no node lines.

### Consequences

- Good, because the collector's image, its rights over the cluster and its configuration language
  stay as they are; the one new right is a read-only directory.
- Good, because the file holds the fields rsyslog writes and nothing else, so a field the journal
  adds later cannot carry an argument out.
- Good, because a cluster test can write a line into the node's file and find it in the security
  tenant, on k3d, with no journal.
- Bad, because the server's setup changes, and an existing server has none of it until it is
  changed. Mitigation: the steps in `docs/INSTALLING.md`, then `ehosctl` in step 2.3.
- Bad, because the lines depend on rsyslog, which Canonical's Ubuntu image installs and EHOS does
  not. A server without rsyslog, or with the journal's forwarding to it turned off, writes no file,
  and nothing says so. Mitigation: a follow-up ([#2844](https://github.com/EmpoweredHouse/eh-os/issues/2844)) makes the operator say so in EHOS's logs, from a
  count of the receiver's on the endpoint it already reads for the exporters' (D-238). It must tell
  a server that was never changed from one that stopped, and k3s's lines can hide that sshd's are
  missing.
- Bad, because SSH and sudo lines share the security store and its queue with the access log. A
  stranger who floods the ingress controller with requests can push them out early, or fill the
  store so that it takes no new line (D-244). Mitigation: the server keeps its file for about 8
  days while rsyslog writes to it, and phase 3 of the plan sends the lines off the server as they are written. A fourth store
  would cost another pod and volume on a minimum server with 8 MiB left.
- Bad, because the collector reads the file and its last rotated one, so when it is down for more
  than a day or two it skips what was compressed meanwhile. The server still has those lines.
- Bad, because the file's group is `root`, so a program on the server that runs in the group `root`
  reads it, and a person in `adm`, who reads `/var/log/auth.log`, does not. Nothing is hidden from
  an administrator: the same lines are in the journal and in Ubuntu's own logs.
- Bad, because a person with a shell on the server can write a line under any of the programs' names
  with `logger -t sshd`. A person with root can also stop rsyslog or empty the file. The lines
  already sent stay; the security logs show what the server said, and prove nothing about a server
  someone else holds as root.
- Bad, because a failed SSH login's line holds the user name as it was typed, and a person can type a
  password there. Such a password is kept with the security logs, as Ubuntu keeps it in
  `/var/log/auth.log`.
- Bad, because cutting sudo's command at its path loses what a command such as `sudo bash -c` ran,
  and `sudo -i` or `su` leave no line for each command run as root. The line still names who ran
  sudo, when, from which terminal, and which program. A person can forge the program's name with a
  working directory that copies sudo's whole order, `USER=root ; COMMAND=...`. They gain little:
  whoever may run `sudo bash` hides more. A variable whose value holds `; COMMAND=`, with a space
  before it, does the same:
  the line keeps the one word after it, and loses the program that ran. Dropping the program from
  each line with a variable would lose it for every honest `sudo NAME=value program`, and leave the
  directory's way open. Counting the `COMMAND=` of a line does not close it either: sudo splits a
  long line, and its first part then looks honest. The server's own file and Ubuntu's logs have the whole line.
- Bad, because the lines of sshd and k3s leave as they were written: the credential redaction
  matches a field's name, and these are plain text. They hold people's user names and addresses.
- Bad, because the node keeps the lines once more than Ubuntu does already, up to 8 days of three
  programs with no limit in bytes between two rotations, and `k3s.service` writes a line for much
  of what Kubernetes' components do. No volume was measured; the security store's own limit bounds
  what it keeps. A server whose rsyslog stopped rotates an empty file no more, so its older copies,
  with sudo's arguments uncut, stay until rsyslog writes again and the daily rotation removes them, about 8 days later, or a
  person deletes them.
- Bad, because rsyslog folds equal lines that follow each other into one, with how many and not
  when.

### Confirmation

- `mix ehos.tofu.check` holds the cloud-init document with the three files and the two commands, and
  a test holds the steps in `docs/INSTALLING.md` to the same files.
- A CI test starts `ubuntu:24.04` with systemd, applies the three files as the rendered cloud-init
  document has them, and makes a real SSH login, real sudo commands and a line from a unit named
  `k3s`. The lines reach `node.log` through the journal, before and after a rotation. The sudo
  commands have an argument, a variable, a long command and a hostile working directory.
- The chart's own configuration, run in the pinned collector over that test's `node.log` and a line
  that is not JSON, leaves no argument in any field.
- The chart's `telemetry_security_test.yaml`: EHOS's collector mounts `/var/log/ehos` read-only
  with no hostPath type, adds no group, reads it in `logs/node`, and sends only to the security
  tenant and the destination; the applications' collector holds none of it.
- `test/cluster/telemetry_test.exs`: a pod writes a sudo line from the same test into the node's
  `/var/log/ehos/node.log`; it is kept in the security tenant, with the node's name and without its
  arguments, and in no other tenant.
- On a real server, the plan's closing run (phase 4): an SSH login and a sudo command there are
  found in the security tenant. Until then the cloud images' own settings for the journal, rsyslog
  and AppArmor are not tested.

## Pros and cons of the options

### A file of EHOS's own that rsyslog writes

- Good, because no image is built, and the fields are fixed by the rule.
- Bad, because it changes the server and relies on rsyslog being there.

### An image of EHOS's own with `journalctl`

- Good, because the server is not changed.
- Bad, because EHOS builds, scans and moves an image of a binary it does not rebuild, puts a shell
  into the collector, and must allow-list the journal's fields, `_CMDLINE` among them, to keep
  sudo's arguments in.

### A small container beside the collector

- Good, because the collector's image stays the contrib project's.
- Bad, because the small container still needs an image with `journalctl`, built and scanned by
  EHOS, and the journal's fields with it.

### The host's own `journalctl`, through `root_path`

- Good, because no image is built and `journalctl` matches the journal.
- Bad, because `chroot` needs root, and a mount of the host's `/usr` and libraries: the collector
  would run as root.

### Ubuntu's own `auth.log` and `syslog`

- Good, because the server already writes them: an existing server sends SSH and sudo lines after an
  upgrade of the chart alone, and `auth.log` holds `su` too.
- Bad, because the collector must mount all of `/var/log`: a mount of one file stays on the old file
  after a rotation. The files belong to the group `adm`, which it would join, and which on Ubuntu
  also reads the kernel's log and the journal's own files, `_CMDLINE` among them.
- Bad, because k3s's lines are only in `syslog`, among every daemon's, and both files are text that
  other programs write commands into, so the fields are not EHOS's to fix.

## More information

Decided under [#2313](https://github.com/EmpoweredHouse/eh-os/issues/2313), step 2.2 of
[logs and audit as evidence](../plans/logs-and-audit-as-evidence.md). The red team of the earlier
draft is on that issue.

The red team of this text ran on 22 December 2026, one round, and is on the same issue. It moved the
cut to the start of the pipeline, made it fail closed, and added the command that makes the
directory, the test with systemd, the steps for an existing server and four of the costs above.

Tried on 22 December 2026 in an `ubuntu:24.04` container with systemd (rsyslog 8.2312.0): the lines of
a real SSH login, real sudo commands and a unit named `k3s` reached `node.log`, before and after a
rotation. The chart's own processors with the cut in front, in the pinned collector 0.162.0, as user
10001 with group 0 and no capability, left no argument in 28 records. In a directory of root's, rsyslog
wrote no line and no error.
