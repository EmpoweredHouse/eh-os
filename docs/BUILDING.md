# Building EHOS

Let's study how Stripe Buzz was created.

CEO delivers VISION.md, REQUIREMENTS.md. vision.md explains the product and its users; requirements.md defines the obligations and evidence needed to deliver it.
CTO delivers ARCHITECTURE.md, TESTING.md and ROADMAP.md.

The architecture is described top-down, from ARCHITECTURE.md to an area and a concept, each marked with how real it is ([D-106](adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)); a component in another repository keeps its own documentation there.

## Principles for building EHOS

1. This repository documentation is a source of truth for the product and engineering.
2. We work with the end vision in mind. Design top-down.
3. We use short loop between deciding, building, using, and correcting the product.
4. We build the core of the product, by using it in our products we develop EHOS based on conversations and feedback.
5. Preserve purpose, decisions, and evidence across people and agent sessions.

## Principles for Agent-Assisted Product Development

1. **Start with observed friction**. Ground the build in a real workflow problem.
2. **Make context shared and persistent**. Preserve purpose, decisions, and evidence across people and agent sessions.
3. **Keep human judgment close to execution**. Humans own outcomes and trade-offs; agents investigate and implement.
4. **Design through working increments**. Use functioning software to test assumptions and refine the experience.
5. **Establish boundaries before adding parallel agents**. Define contracts, ownership, and integration checks.
6. **Require evidence of the result**. Verify actual behavior and challenge assumptions.
7. **Turn repeated corrections into reusable guidance**. Improve instructions, examples, and checks when misunderstandings recur.
