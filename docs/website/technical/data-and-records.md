---
title: Where are the data and the records?
description: Where the data of an application is, who makes the backups, and what EHOS and the applications record.
visibility: public
---

# Where are the data and the records?

This page is for a technical partner of a company. It says where the data of an application is, who
makes the backups, and which records exist.

## The database

Each application has its own schema in each environment, with its own roles in PostgreSQL. The
program that runs can read and write rows, but cannot change the schema. Trial environments and
production use different databases.

The company chooses where the database is:

| | At a cloud provider | On the server of EHOS |
| --- | --- | --- |
| Use it for | Production | Trials, and the start of a project |
| Who runs it | The provider, such as Google Cloud SQL | EHOS |
| Backups | The provider, as the company sets them | Not made by EHOS. The company must arrange them |
| Failover | The provider, as the company sets it | One instance by default. An installation can add more, on the same server |
| Who makes the schema and the roles | EHOS | EHOS |

For a database at a provider, EHOS connects with TLS and checks the certificate. EHOS checks each
hour the TLS, the version of PostgreSQL and the rights of its own role there. If the check does not
pass, EHOS starts no new deployment there.

## The records of an application

An application keeps three records in its own database:

- **Its events**: what occurred, who caused it, and which version of the contract was in force. The
  event and the change are one transaction.
- **Its decisions**: which calls it allowed and which it refused, for each caller that it
  recognised.
- **Its commands**: what became of each one, such as accepted, or refused by a rule.

A developer can compare the events with the contract. The report shows, for a period, what occurred
as agreed, what never occurred, and which promises of the process were kept or broken. The report
runs in the application.

## The records of EHOS

EHOS records its decisions about people, roles, deployments, promotions and secrets, with the person
who asked. It records allowed changes and refusals. EHOS and an application do not read the records
of each other.

## Logs

EHOS collects the lines that each application writes, and keeps them for a number of days. A person
with the correct role reads them in the console or with `ehosctl`, for one application in one
environment. EHOS records who read them.

## Next steps

- [How is EHOS installed, and what occurs when it stops?](installation-and-failure.md)
- [How does EHOS control access?](access.md)
