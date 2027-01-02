---
title: How does one process pass through EHOS?
description: One example, from an order to an invoice, shows how the parts of EHOS work together, from the first conversation to the work of each day.
visibility: public
---

# How does one process pass through EHOS?

This page follows one process through all of EHOS. A company sells office furniture. It wants its
own application for orders, and it already has one for invoices. The company is an example.

![A process becomes a contract, the application built around it runs as a candidate, a person approves it, and its events continue the process in a second application](../../architecture/img/process.svg)

The numbers in the picture are the numbers of the sections below.

## 1. The company describes the process

The process owner tells a developer how an order works: who accepts it, which rules apply, and what
must follow. The developer writes this as a contract, in the words of the company. In this contract,
a salesperson enters an order and a manager accepts it. An accepted order has a delivery address.

## 2. The team builds the application

The team starts from an application template. It gives each new application the same sign-in, the
same look and the same steps that build a version. The team, or an AI agent, writes the part that is
specific to orders. The contract gives tests for this code.

## 3. People try the version with sample data

EHOS runs the new version in an **ephemeral environment**. This is a temporary place that belongs to
one application, with its own data. The application fills it with the sample orders that the team
prepared. People open a link and try the version. A version on trial is a **candidate**. The orders
of real customers are in another place, so the trial does not touch them.

## 4. The process owner approves the version

A person asks EHOS to move the version to production, the place of the real work. This move is a
**promotion**. The process owner sees the request and approves it or refuses it. An administrator of
EHOS can also do this. The first version brings new permissions, so the person who approves it also
needs the right to accept them. EHOS records who asked and who decided. It accepts only a version
that runs in an ephemeral environment of that application, so that people can try it before they
decide.

## 5. EHOS puts the same version into production

EHOS deploys exactly the version from the ephemeral environment. The team does not make it again. If
a later version does not start, EHOS puts back the last version that worked, if both use the same
database.

## 6. People do their daily work

A **command** is a thing that a person asks an application to do. Anna works in sales. She signs in
through EHOS and opens the application for orders. Her role lets her enter an order. She enters one,
and then tries to accept it. The application refuses, because her role does not allow this. Her
manager accepts the order, and the application checks the rules first.

People can also work from an AI assistant, such as Claude. The assistant acts as the person who
signed in. It can do only what the application opens to assistants and what that person may do.

## 7. The application records what occurred

The application records the **event** "order accepted", with the person and the time. It saves the
record and the change to the order together. If it cannot save one, it saves neither. The
application also records that it refused the second request of Anna.

The record uses the words of the contract. So a developer can start a comparison in the application:
what the company agreed, and what occurred. The comparison shows, for example, a step that never
occurred.

## 8. The next application continues the process

The application for invoices needs to know about the order. Its contract asks for the event "order
accepted". A person allowed this when they approved that application. EHOS carries the event to it,
and it prepares the invoice. No person copies data from one application to the other, and the team
builds no special connection.

If a later version of the application for orders stops this event, EHOS refuses to put that version
into production. A person who may decide for both applications can still choose to do it, and gives
a reason.

## Next steps

- [What does a company get from EHOS?](what-a-company-gets.md) lists the results of this path.
- [What does EHOS do today?](what-ehos-does-today.md) gives the full list of functions.
