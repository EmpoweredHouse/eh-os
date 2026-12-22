---
title: How does EHOS control access?
description: How people sign in, where their rights come from, and where a request is refused.
visibility: public
---

# How does EHOS control access?

This page is for a technical partner of a company. It says how a person signs in, where the rights
come from, and which part refuses a request.

![Who acts, on the left: a person, a deployment identity and a workload principal; the governance plane of EHOS in the middle, which issues credentials; an application on the right, which checks the credential](../../architecture/img/authority.svg)

## From a contract to a right

- A **capability** is the right to do one thing in an application. It lets a person give a command, read
  with a query, or record an event that the person saw. The library derives it from the contract.
- A **role** is a set of capabilities. The application declares its roles.
- A **role binding** gives a role to a person, for one application in one environment. A person who
  may manage access makes it in the console or with `ehosctl`.

A role binding in a trial environment gives nothing in production.

## Sign-in

People sign in to EHOS, and through it to the applications, with OpenID Connect. The application
does not see the password. EHOS gives the application a credential for the person. It lasts about 10
minutes, and the application renews it. EHOS decides each renewal again, so a right that was removed
ends within about 10 minutes.

## Where a request is refused

The application decides each call itself. It checks the signature of the credential with the public
key of EHOS, and then the capability. Then the engine, the part of `ehos_contract` that runs the
contract, checks the rules. The application does not ask EHOS for each call. The application records
its decision on the capability, also when it refuses.

EHOS decides what a person does in its own console and API from the role bindings.

## AI assistants

A person can use the applications from claude.ai, Claude Code or ChatGPT, through the MCP server of
EHOS. MCP is the common standard that connects assistants to other programs. These rules apply:

- An administrator allows each assistant.
- The person signs in with their own account, and agrees to read, or to read and write.
- The application says which capabilities are open to assistants. An application from the template
  opens all of them until the team hides some.
- The application decides the call, as it decides a call from its own pages.

## Next steps

- [How do applications exchange events?](events.md)
- [Where are the data and the records?](data-and-records.md)
