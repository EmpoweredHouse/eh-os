---
status: accepted
date: 2026-10-23
decision-makers: [Emil]
consulted: []
---

# D-137 · The landscape tells a reader how many applications there it leaves out for them, and names none of them

*Amended by [D-41](0041-integration-events-publish-consumes-and-inbox.md) (accepted, 27 November
2026, not built yet):* once EHOS grants subscriptions, a reader also learns, for each name published
by an application the reader may open there, how many applications it may not open are granted
that name, and none of their names. Whether a publication is in force, and its fields, are shown
only to a reader who may open the publishing application.

## Context and problem statement

An environment's landscape ([D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md))
draws only the applications the reader may open in that environment: today a holder of
`ehos.application.register` or `ehos.application.deploy` for the application there, by the rule
`Ehos.Deployments.visible_environments/2` applies
([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md),
[#647](https://github.com/EmpoweredHouse/eh-os/issues/647)). D-123 says the landscape names no
other application, beside the picture included, and
[the landscape's page](../architecture/system/landscape.md) says the same.

So a reader who may see two of an environment's seven applications is shown a picture of two, and
nothing on it says that it is a part. They cannot tell a small system from a large one they see
little of, so they have no reason to ask for more access, and no way to know that the picture
they act on, before a promotion say, leaves something out. The landscape is the one view of the
applications as one system; a picture that looks whole when it is not works against that.

What a reader may learn of the applications they cannot see is a question of authority, not of
layout: an application's name can say something its owners would rather not ("layoffs-planner"),
and so can the names its facts are published under. This record decides how much the landscape
says of them.

## Decision drivers

- The reader is told when the picture is not the whole environment, so they know to ask for
  access and do not take a part for the whole.
- Nothing of an application the reader may not see is named: not the application, not a domain,
  not a fact published under it, beyond the one name D-123 already lets through, a name a visible
  application subscribes to, which begins with its publisher's. D-123's rule holds for names.
- The same answer from the console, from `GET /api/v1/environments/:name/landscape` and from
  `ehosctl landscape`.
- A change that EHOS can make alone, now, to find out whether readers act on it, without changing
  eh-os-contract's graph format or its canvas.

## Considered options

1. As today: draw only what the reader may see, and say nothing of the rest.
2. A count: beside the picture, how many applications with an `active` deployment in that
   environment the reader may not see, and nothing else of them.
3. Anonymous boxes: draw each application the reader may not see as a box with no name, and the
   edges between it and the visible ones as dashed lines, without the names facts are published
   under.
4. Greyed boxes: draw every application of the environment, with the ones the reader may not see
   greyed, named, and not opened.

## Decision outcome

Chosen option: **"A count"**, because it tells the reader the picture is partial, which is what
they lack, while saying of the others nothing but how many there are, and EHOS can say it from what
it already reads for the landscape.

What is counted is the applications with an `active` deployment in the environment, so those
running there, that the reader may not see there by the same rule that decides the boxes.
Applications with none (only failed, or ones rolled out and withdrawn) are not counted, as the
visible ones with none are named beside the picture rather than drawn. The count is part of what is
said beside the picture: on the console's page, and in the API's answer as
`beside.hidden_applications`, which `ehosctl landscape` shows. It is joined with the landscape,
when it is read, and kept nowhere, as the landscape is.

If the count proves not enough, the next option is **anonymous boxes** (option 3), not greyed
ones. "Not enough" means readers who ask for access cannot say what for, or a reader needs to know
that a fact of theirs is subscribed to outside what they see, before a promotion that would stop
publishing it. Option 3 needs eh-os-contract's join to drop names from a subgraph and its canvas
to draw a nameless box and a dashed edge, released and taken up here; and a decision of its own on
whether the edges keep the names facts are published under, since a name begins with its
publisher's name and so names the application. That is its own record, superseding this one.

### Consequences

- Good, because a reader sees that the picture is partial, and how partial, and can ask an
  administrator for the role that would show them more.
- Good, because no name of an application, a domain or a fact the reader may not see is shown
  that D-123 did not already show.
- Good, because it is EHOS's alone: no change to eh-os-contract's graph format or canvas.
- Bad, because the count is information D-123 did not give: a reader learns how many applications
  run in an environment they partly see, and, by reading it again, when one comes or goes. It is
  given only to a reader who may read that landscape at all, so someone who may deploy or register
  an application there; in an ephemeral environment, which holds one application, it is always
  nought.
- Bad, because the reader learns that something is missing but not what, so whoever they ask for
  access has to find out which application they need. An administrator sees every application, so
  can. Option 3 is the answer if this proves too little.
- Neutral: `ehosctl` 0.25.0 and earlier ignore a key of `beside` they do not know, so they keep
  working against an EHOS that sends the count, and show it once a release of `ehosctl` reads it.

### Confirmation

- `Ehos.Landscape.ReadingTest`: for a reader who may see some of
  an environment's applications, `of_environment/2` counts those with an `active` deployment there
  that they may not see, does not count one with none, and the answer holds no name of the hidden
  ones but one a visible application subscribes to.
- `EhosWeb.LandscapeControllerTest`: the API's answer carries `beside.hidden_applications`, and no
  name of a hidden application anywhere in its body, for one no visible application subscribes to
  (a name one subscribes to is drawn as D-123 says).
- `EhosWeb.LandscapeLiveTest`: the console's page says how many are left out, and says nothing of
  them when there are none.
- [TESTING.md](../TESTING.md), stage 16's row, "a reader shown no box, contract or name of an
  application they may not open, beside the picture included", still holds: a count names none.

## Pros and cons of the options

### As today

- Good, because it gives away nothing D-123 did not.
- Bad, because a partial picture looks whole, and the reader neither knows to ask for more nor
  that they act on a part.

### A count

- Good, because it says the picture is partial with the least that can be said.
- Good, because EHOS already knows it when it joins the landscape: the applications with a
  deployment there and which of them the reader may see.
- Bad, because the reader cannot tell which applications are missing, or how they connect to the
  ones they see.

### Anonymous boxes

- Good, because the reader sees where their applications connect to ones they cannot see: that a
  fact they publish is subscribed to, which matters before a promotion
  ([D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)).
- Bad, because the shape of the hidden part, how many boxes and how they are joined, says more
  than a count, and a fact's name says which application publishes it unless it is dropped too.
- Bad, because it needs eh-os-contract's join and canvas to change, a release there, and a new
  version taken up here.

### Greyed boxes

- Good, because the reader can name exactly what to ask for.
- Bad, because it shows every application's name to anyone who may read any part of the
  landscape, which is what D-123 kept from them; whether names may be shown is the decision, and
  a greyed style does not change it.

## More information

Decided in a working session on the console's landscape; building it is
[#942](https://github.com/EmpoweredHouse/eh-os/issues/942). Revisit when
readers ask for access without being able to say what for, or when a promotion's check
(D-132) is refused for a subscriber the person promoting could not see in the landscape: both are
the signs, above, that option 3 is needed.

Clarified on 23 October 2026, under #942, after the review of
[#943](https://github.com/EmpoweredHouse/eh-os/pull/943): a decision driver, a consequence and the
Confirmation now say that the count adds no name beyond the one D-123 already lets through, a name a
visible application subscribes to. The decision is unchanged.
