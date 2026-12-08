# Why build company software on EHOS

This page tells a business owner or a technical partner why a company can build its own software
on EHOS. The alternative is to buy a SaaS product. The [vision](VISION.md) says what EHOS is. This page says
why that is useful now. The [glossary of eh-os](architecture/glossary.md) and the
[glossary of the contract library](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract/docs/glossary.md)
define the words of this page.

## What changed in the cost of software?

AI agents make it fast to write an application. They do not make it cheaper to run one.

A company that builds its own application must still do these tasks:

- deploy it and update it;
- control who can do what in it;
- keep a record of who did what, and why;
- connect it to the other applications of the company;
- watch it and repair it when it fails.

These tasks cost the same for an application of 10 users and for one of 10,000 users. For a
small internal application, these tasks cost more than the code. EHOS does these tasks one time,
for each application that the company deploys on it.

## Why do companies buy SaaS today?

Before, a company bought SaaS because it could not pay to build and run its own software. The
SaaS model has these costs:

- The company pays for all the functions of the product. It often uses a small part of them.
- The company pays for each user. If a person uses 3 products, the company pays 3 times for that
  person.
- If the product does not fit the process of the company, the company has two choices. It pays
  the vendor to change the product, or it changes its own process to fit the product.
- Each product keeps its own data. The company must buy or build connectors to keep the data of
  the products in agreement.

When a company builds only the part that it uses, these costs go away. EHOS makes the remaining
cost, to run the application, small.

### Example: a packaged system that did not fit

A manufacturer installed a packaged warehouse system. The project cost 3 times its budget.
Production fell by about 20% while the company changed its work to fit the system. The company
then asked for software that follows its own process, with the controls and records of a SaaS
product.

### Example: a large product for a small need

A broadcaster used the same media archive as a large news channel. It did not need the news
functions or the large search engine. A small application replaced the archive and did the work
faster.

## What if a company does not know how to describe its process?

Some companies buy SaaS because the product brings a standard way to work. They do not know
their domain well enough to design one.

For these companies, the start is a copy of a known product, not an empty page:

1. A team selects the product that the market considers the best for the problem.
2. The team describes its business as contracts, and builds an application on EHOS with the
   same functions. The application uses the design system of EHOS.
3. The company tries the application with sample data in an ephemeral environment.
4. The company keeps the part that it needs and changes the contracts to fit its process.

The company starts from a known standard and changes only what is different in its work.

## What does EHOS give to each application?

Each application on EHOS starts from a contract. A contract describes the commands, the events and
the queries of one part of the business. EHOS and the contract library use the contract for these
functions:

| Function | What it gives the company |
| --- | --- |
| Capabilities from the contract | The engine derives a capability from each command and query. Nobody writes the permissions by hand. |
| Roles and role bindings | Each application declares its roles, and each role is a set of its capabilities. A person who may manage access binds people to these roles in the console. |
| A record of each decision | The application records each allowed or refused request, and each event, with the person who caused it. |
| Events between applications | Applications exchange events through EHOS. An application uses the events of another application without a custom connector. |
| A map of the applications | The landscape shows the applications of an environment, their contracts and the events between them. It shows what the applications declare, not what occurs at run time. |
| Ephemeral environments | A person tries a version with sample data before it goes to production. The environment fills itself with the sample data of the application. |
| Promotions | The process owner approves each version before it goes to production. |
| AI assistants | A person uses an application from an AI assistant, signed in as themselves. The assistant can use only the capabilities that the contract opens to assistants and that the person has. |

A contract is not complete before the work starts. The team writes a small contract, builds the
application, tries it, and then adds to the contract. The contract and the application grow
together.

### Example: an assignment of crews

This example describes a need of a company. The applications do not exist yet.

A company sends crews to offshore wind turbines for 6 weeks. Each person in a crew must have
valid certificates and the correct skills. One application holds the skills and certificates of
the people. A second application plans the crews. The second application uses the events of the
first through their contracts, not through a custom connector.

## What does EHOS not do?

EHOS does not remove the work to understand a business. A team must still learn the process from
the people who do it, and agree on the contracts with the process owner.

These limits apply now:

- EHOS does not record that the process owner approved a contract.
- EHOS does not compare what an application declares with what it does at run time.
- EHOS does not yet give shared services for business context, AI models or company policies.
  The [vision](VISION.md) describes them.
- The access from AI assistants is in development. Some parts are not complete.
- EHOS does not change an application from a chat message. A person changes the code, and the
  pipeline builds a new version for a review.
- EHOS has no catalogue of ready applications yet. Each application starts as a project of its
  own.

The [architecture](ARCHITECTURE.md) shows how real each part is.

## Next steps

- [The vision of EHOS](VISION.md): the users, the principles and the scope.
- [The requirements](REQUIREMENTS.md): what the first pilots must show, such as the reuse of a CRM
  for a second company.
- [The architecture](ARCHITECTURE.md): the parts of EHOS and how real each part is.
- [Install EHOS and deploy an application](INSTALLING.md).

## Background

- [Roles and the union credential](adr/0031-roles-and-the-union-credential.md)
- [A capability names a command, a query or a recording](adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)
- [An ephemeral environment belongs to one application and seeds itself](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)
- [Production is reached only by a promotion](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)
- [A person reaches applications from an AI assistant through one MCP server](adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)
