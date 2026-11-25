---
status: accepted
date: 2026-11-25
decision-makers: [Emil]
consulted: [D-170, D-187, D-189, D-192, D-196, D-198, "docs/plans/a-database-outside-the-installation-as-a-resource.md"]
---

# D-200 · A release offers a database outside the installation once its check has passed on Cloud SQL, and the run on RDS follows without holding it

Amends: [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md),
whose "More information" settles the check's list by a run on each cloud before a release offers
the feature.

## Context and problem statement

D-170 lets an installation list a PostgreSQL database that the company runs outside it, such as one
on Cloud SQL or RDS. Its "More information" says that nobody has checked the check's list on those
providers, that a check that cannot pass on a provider refuses every deployment there, and so that
"the check's list is settled by those runs before a release offers it". The chart held the list
back behind `dataResources.externalUnderDevelopment` until then, and the user decided on
18 and 20 November 2026 that the flag stays until both runs.

Two runs on Cloud SQL are done
([#1773](https://github.com/EmpoweredHouse/eh-os/issues/1773)): from a local cluster at the
instance's public address, and from a server made by `deploy/tofu/gcp` at its private address. The
whole check passed on both, and the runs answered D-170's open questions for Cloud SQL. The run on
RDS needs an AWS account, which does not exist. On 25 November 2026 the user parked it
([#1859](https://github.com/EmpoweredHouse/eh-os/issues/1859)) and chose that it does not hold the
plan.

## Decision drivers

- A company on Cloud SQL can use the feature, which the runs showed works there.
- An administrator on another provider knows before they list a database that EHOS has not checked
  it there.
- No guard is kept that a later release must remember to remove.

## Considered options

1. Remove the flag now. The guide says that the check has run on Cloud SQL alone, and the run on RDS
   follows in #1859.
2. Keep the flag until the run on RDS, as D-170 and the decision of 18 and 20 November 2026 say.
3. Remove the flag, and have the chart take a host on Cloud SQL alone until RDS has run.

## Decision outcome

Chosen option: **"Remove the flag now"**, because the check is settled on the provider where it
ran, and the guide names the provider where it did not.

### Consequences

- Good, because a company on Cloud SQL lists its database with a released chart and
  `ehosctl resources add-database`, with no value set by hand with Helm.
- Bad, because a release offers the feature on RDS unchecked: a line of the check that RDS cannot
  pass refuses every deployment there, and nothing says so before the check runs. Mitigation: the
  guide, the chart's README and the changelog say that RDS has not been checked, and link #1859.
- Bad, because the picture of the threat model does not show the boundaries of a database outside
  the installation yet; its table has their rows. Mitigation: the plan's last step adds them to the
  picture.
- Neutral: an installation that holds `dataResources.externalUnderDevelopment` keeps it in its
  values, and the chart ignores it. `ehosctl` keeps passing it, which EHOS 0.30.0 and 0.31.0 still
  need.

### Confirmation

The chart's test "takes the list whatever the former development flag says"
(`deploy/charts/ehos/tests/data_external_test.yaml`) renders the list with the flag `false`. The
run on RDS (#1859) confirms or refutes the check's list there.

## Pros and cons of the options

### Remove the flag now

- Good, because the feature reaches the companies that it was checked for.
- Bad, because RDS is offered before it is checked.

### Keep the flag until the run on RDS

- Good, because D-170's rule holds as written.
- Bad, because a company on Cloud SQL waits for an account that nobody has, and the plan cannot
  close.

### Take a host on Cloud SQL alone

- Good, because nothing unchecked is offered.
- Bad, because a host name says nothing reliable about the provider: a company's own name points at
  Cloud SQL as well as RDS, and a self-run server is neither. The chart would refuse correct entries
  and admit wrong ones.

## More information

Decided under [#1773](https://github.com/EmpoweredHouse/eh-os/issues/1773), the user's word of
25 November 2026.

Revisit when the run on RDS (#1859) finds a line of the check that RDS cannot pass, or a provider
other than Cloud SQL and RDS is asked for.
