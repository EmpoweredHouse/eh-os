---
title: What is EHOS?
description: EHOS is a platform for the software that a company builds and owns. The company describes its process, and EHOS does the common work for each application.
visibility: public
---

# What is EHOS?

EHOS is a platform for the applications that a company builds and owns. It deploys them, controls
who can use them, records decisions and connects the applications to each other. This page gives the
idea in three parts, for a reader who does not know EHOS.

## The company describes its process as a contract

A **contract** is a description of one part of the business that software can use. It is not a legal
document. It names:

- what a person can ask the application to do, such as "accept an order";
- what the application records when this is done, such as "order accepted";
- what a person can read, such as "the open orders";
- the rules, such as "an accepted order has a delivery address";
- examples, such as "the application refuses an order without an address".

The words are the words of the company. The **process owner**, the person who is accountable for the
process, can read them.

## The application follows the contract

The team builds the application around the contract, often with the help of an AI agent. The
contract is part of the application, so the two change together.

The contract does work in the application:

- It gives the list of permissions. Nobody writes that list by hand.
- It gives tests from the examples, which show if the code follows them.
- It gives the words in which the application records what occurs. A developer can then compare the
  record with the contract.

## EHOS does the common work one time

Without a platform, each application needs its own sign-in, its own access control and its own way
to production. On EHOS, each application uses the same ones. The company builds only the part that
is specific to its business.

EHOS runs on a server of the company. The applications run beside EHOS, and each one keeps its own
data. EHOS does not read the code of an application. It reads descriptions that come with the
application: its permissions, its roles, what it needs, and what it exchanges with other
applications.

## Next steps

- [How does one process pass through EHOS?](one-process.md) follows an order from the first
  conversation to the invoice.
- [What does a company get from EHOS?](what-a-company-gets.md) lists the results.
