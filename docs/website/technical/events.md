---
title: How do applications exchange events?
description: How an event of one application reaches another one, who allows it, and what occurs when a part is down.
visibility: public
---

# How do applications exchange events?

This page is for a technical partner of a company. It says how applications work together without a
connector for each pair, and without access to the data of each other.

## The rule

Each application owns its data. Another application does not read its database. It can receive the
events that the owner publishes. For example, the application for orders publishes "order accepted",
and the application for invoices subscribes to it.

## The path of an event

1. The contract of the first application names the events that it publishes, with their fields.
2. The contract of the second application names the events that it subscribes to.
3. These names are part of the authority of a version. A person with the right to accept it approves
   them with the deployment.
4. The first application records the event in its own log, together with the change.
5. EHOS carries the event to each application that has the right to get it.
6. The second application does its work. If the same event comes again, it ignores the copy.

The name of an event has a version, such as `orders.order_accepted.v1`, so a new form of the event
gets a new name. The library refuses to publish a field that the contract marks as personal data.

## When a part is down

- If the second application is down, the event waits for it. An installation sets the limit in time
  and in size. The default time is 7 days.
- If the second application cannot take an event after 10 deliveries, EHOS sets the event apart and
  shows it in the console. A person can then send it again or drop it.
- Events continue to move when the governance plane is down.

## The map

The console shows the **landscape**: the applications of one environment, and the events between
them. EHOS draws it from what the applications declare.

## Calls between applications

The pages of one application can also call another application as the person who is signed in. A
person who may deploy the second application must allow this. The second application then decides
each call from the credential of that person.

## Next steps

- [Where are the data and the records?](data-and-records.md)
- [Which parts does EHOS have?](the-parts.md)
