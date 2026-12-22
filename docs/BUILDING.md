# How EHOS is built

This page is for a person who wants to change EHOS. It says which documents decide what EHOS is,
and the principles that the people and the AI agents who build EHOS follow.
[CONTRIBUTING.md](../CONTRIBUTING.md) gives the rules for code, tests and decision records.

## Which documents decide what EHOS is?

The documentation in this repository is the source of truth for the product and for its
engineering. A change in behaviour updates the document that describes it in the same pull request.

| Document | What it decides |
| --- | --- |
| [VISION.md](VISION.md) | What EHOS is, and for whom |
| [REQUIREMENTS.md](REQUIREMENTS.md) | What EHOS must do, and the evidence that shows it |
| [ARCHITECTURE.md](ARCHITECTURE.md) | The parts of EHOS and how real each part is |
| [TESTING.md](TESTING.md) | What counts as proof |
| [ROADMAP.md](ROADMAP.md) | The stages, their order, and the current stage |
| [The decision records](adr/README.md) | Why each costly or disputable choice was made |

The architecture is described from the top down: from ARCHITECTURE.md to an area, then to a concept.
Each part shows how real it is. A component in another repository keeps its own documentation there.

## Principles for the product

1. Keep the documentation in this repository as the source of truth.
2. Design from the top down, with the target of the product in mind.
3. Work in short loops: decide, build, use and correct.
4. Use EHOS in our own products, and change it from what their users say.
5. Keep the purpose, the decisions and the evidence in the repository. Each person and each agent
   session then continues from the same context.
6. End each stage with working software and with evidence from the build that was tested. Keep each
   failed, blocked or skipped check visible. Do not lower a threshold so that a build passes.

## Principles for work with AI agents

1. **Start from a real problem.** Base each piece of work on a problem in a real process.
2. **Keep the context shared.** Write the purpose, the decisions and the evidence where the next
   person or agent reads them.
3. **Keep human judgment near the work.** People own the outcomes and the trade-offs. Agents
   investigate and implement.
4. **Design with working software.** Test each assumption with a working increment.
5. **Set the boundaries before you add parallel agents.** Define the contracts, the owners and the
   checks between the parts.
6. **Ask for evidence of the result.** Verify what the software does, and question each assumption.
7. **Turn a repeated correction into guidance.** When the same mistake occurs again, improve the
   instructions, the examples or the checks.

## Next steps

- [CONTRIBUTING.md](../CONTRIBUTING.md): the rules for code, tests, commits and pull requests.
- [DEVELOPMENT.md](DEVELOPMENT.md): how to run EHOS and its tests on your machine.

## Background

- [The architecture is described in three levels](adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)
- [One repository for the specification and the code](adr/0025-one-repository-for-specification-and-code.md)
