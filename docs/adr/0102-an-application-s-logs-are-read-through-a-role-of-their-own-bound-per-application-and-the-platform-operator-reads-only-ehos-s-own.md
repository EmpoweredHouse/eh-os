---
status: accepted
date: 2026-10-14
decision-makers: [Emil]
consulted: [D-31, D-93, "#485", "#489"]
---

# D-102 · An application's logs are read through a role of their own, bound per application, and the platform operator reads only EHOS's own

Amends [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md):
who holds `ehos.telemetry.read`, and what reading EHOS's own logs needs. The rest of D-93 stands.

## Context and problem statement

D-93 made reading logs one capability, `ehos.telemetry.read`, bindable at the three scopes a
platform role has ([D-31](0031-roles-and-the-union-credential.md)): the whole platform, one
application, or one application × environment. It joined three roles:

- `ehos.administrator`;
- `ehos.application_administrator`;
- `ehos.platform_operator`.

The same capability at the whole platform also reads EHOS's own logs, the `ehos-system` tenant.

D-93 also names the cost: "a secret or a person's data that a workload writes to its log is kept for
the retention period and readable by anyone bound `ehos.telemetry.read` on that application". Whoever
reads an application's logs reads what the application writes there:

- a crashed process's state;
- an exception's report;
- whatever its own code logs.

That can be data the same person could not see in the application itself, where a business
capability decides. On Stage 15's step 6 (#485) the user asked whether collecting logs
automatically is safe in exactly that case: someone who may not receive an application's events,
but may read its logs.

`ehos.platform_operator` runs environments and resources. Because of the capability above, binding
the role at the whole platform also made the operator a reader of every application's logs. Running
the platform does not need that. It does need EHOS's own logs, to see why EHOS fails.

## Decision drivers

1. Reading an application's data through its logs is granted for that, on purpose, per application,
   never as a side effect of running the platform.
2. Whoever runs the platform can still read why EHOS itself fails.
3. One authorization path and one record of every read, unchanged (D-31, D-93's driver 2, FM-21).
4. No new mechanism: roles are code, and a binding is the only way authority is given.

## Considered options

1. **Keep D-93 as it is**, and only say in the capability's description what reading the logs
   reveals.
2. **Take `ehos.telemetry.read` from `ehos.platform_operator`. A role of its own, `ehos.log_reader`,
   holds it, bound per application or application × environment. The operator keeps EHOS's own logs
   through a capability that reads only those, `ehos.platform_telemetry.read`.**
3. As option 2, but with no capability of the operator's own. EHOS's own logs need
   `ehos.log_reader` at the whole platform, which also reads every application's.

## Decision outcome

Chosen option: **"2"**, decided by the user on 14 October 2026 under #489. It keeps the operator able
to read what EHOS writes, and gives an application's logs only to someone bound to read them.

- **`ehos.telemetry.read` reads an application's logs only.**
  - It is held by `ehos.administrator`, `ehos.application_administrator` and a new role,
    `ehos.log_reader`, which holds it alone.
  - `ehos.platform_operator` no longer holds it.
  - Bound at the whole platform, it reads every application's logs, and no longer EHOS's own.
- **`ehos.platform_telemetry.read` reads EHOS's own logs, the `ehos-system` tenant**, and has effect
  only at the whole platform: bound with a role at an application, it reads nothing, as every
  platform capability's check at the whole platform already is. It is held by `ehos.administrator`
  and `ehos.platform_operator`.
- **`ehos.application_administrator` keeps reading its application's logs.** It holds
  `ehos.role_binding.manage` within its application, so it could bind itself `ehos.log_reader`
  there anyway. Taking the capability away would protect nothing.
- **Each capability's description says what it reveals.** "Read an application's logs within scope:
  whatever the application writes, which may hold its users' data and a crashed process's state."
- **Every read is recorded as before** (`telemetry.read`), with the capability that allowed it.

### Consequences

- Good, because running the platform no longer brings every application's data with it. The people
  who read an application's logs are the ones bound for it, and the console's role bindings show
  them.
- Good, because an operator still reads EHOS's own logs, which hold no application's data.
- Bad, because one more role to understand and bind.
  - Mitigation: its name and description say what it gives, and it holds one capability.
- Neutral: no installation loses anything it had: `ehos.telemetry.read` came with Stage 15 and
  was never released before this record changed it.
- Neutral: an application's own author still decides what reaches its logs. This record narrows who
  reads them, not what they hold. Keeping data out of them is the template's job
  ([EmpoweredHouse/ehos-tools#234](https://github.com/EmpoweredHouse/ehos-tools/issues/234)).

### Confirmation

- `test/ehos/authority_test.exs`: the declared roles, with `ehos.platform_operator` holding
  `ehos.platform_telemetry.read` and not `ehos.telemetry.read`, and `ehos.log_reader` holding only
  `ehos.telemetry.read`.
- `test/ehos/telemetry_test.exs`:
  - a platform operator is refused an application's logs and reads EHOS's own;
  - `ehos.telemetry.read` at the whole platform reads an application's logs and is refused EHOS's own;
  - each refusal is recorded (FM-21 in [TESTING.md](../TESTING.md#authority)).

## Pros and cons of the options

### Option 1, a better description alone

- Good, because nothing changes for an installation.
- Bad, because the operator still reads every application's data, the case the user asked about.

### Option 2, a role of its own, and EHOS's logs apart

- Good, because it meets every driver: on purpose, per application, and the platform still
  debuggable.
- Bad, because one more role and one more capability.

### Option 3, a role of its own, and nothing apart for EHOS's logs

- Good, because one capability fewer.
- Bad, because an operator who must see why EHOS fails gets every application's logs with it, so
  driver 1 is lost again wherever EHOS needs debugging.

## More information

Decided under [#489](https://github.com/EmpoweredHouse/eh-os/issues/489), from the question asked on
[#485](https://github.com/EmpoweredHouse/eh-os/issues/485). Revisit if a role made of the
capabilities an installation chooses replaces the declared roles, or if the logs of EHOS itself come
to hold an application's data.
