---
title: What does EHOS do today?
description: The functions of EHOS that work now, in one table for a company and its technical partner.
visibility: public
---

# What does EHOS do today?

This page lists the functions of EHOS that work now. It is for a company that compares EHOS with its
needs, and for its technical partner. Applications in production use run on EHOS.

| Area | What works |
| --- | --- |
| Contract | A team describes a part of the business as a contract. The permissions, the tests and the descriptions of the application come from it. |
| New application | One command makes a new application from an application template, with sign-in and the common look. |
| Trial | EHOS runs a version in an ephemeral environment, a temporary place that can have sample data. Each change that developers propose can get a place of its own. |
| Approval | A version reaches production only from an ephemeral environment and after an approval. EHOS records who asked and who approved. |
| Sign-in | People use one account for EHOS and for the applications. |
| Access | People get roles for each application. A role in a trial gives no rights in production. |
| Records | EHOS records its decisions about access, deployments and approvals. Each application records its events and its decisions on requests. |
| Comparison | A developer can compare the contract with the record of the application, for a period. |
| Events | Applications exchange events through EHOS. Each application gets only the events that it is allowed to get. |
| Map | The console shows the applications and the events that their contracts name. |
| AI assistants | A person uses the applications from Claude or ChatGPT, with their own rights or fewer. |
| Mail | An application sends mail through EHOS after an administrator allows it. |
| Data | Each application has its own part of a database (PostgreSQL). The database can be at a cloud provider, which makes the backups as the company sets them, or on the server of EHOS. |
| Logs | People with the correct role read the logs of an application in the console. |
| Tools | The console and a command line do the work of a developer and an administrator. |
| Installation | One tool installs EHOS on a server and updates it. |

## Next steps

- [How does one process pass through EHOS?](one-process.md) shows these functions in one example.
- [ehos_contract](https://github.com/EmpoweredHouse/ehos_contract) is the open source library for
  contracts.
- [ehos-tools](https://github.com/EmpoweredHouse/ehos-tools) has the command line and the template
  for a new application.
- To report an error in one of these two, open an issue in its repository. To ask a question, use its
  discussions.
- [What may a company do with EHOS, and who helps?](license-and-support.md) explains the license.
- [Who can build an application for us?](what-a-company-gets.md#who-can-build-an-application-for-us)
  says who can do this work for a company.
