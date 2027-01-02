# Test the package with a new reader

This page is for the person who changes the package. The test shows if a reader who does not know EHOS
understands the pages. Give the reader only the public pages and their pictures. Ask the questions, and
compare the answers with the expected ones. A person or a new AI agent can be the reader.

## The story

| # | Question | Expected answer |
| --- | --- | --- |
| 1 | Which two problems does EHOS work on? | The cost to run an application, and software that moves away from what the company agreed |
| 2 | What is a contract here? Is it a legal document? | A description of one part of the business that software can use; not a legal document |
| 3 | Who writes the contract, and who is accountable for the process? | A developer writes it with the process owner, who is accountable |
| 4 | What must occur before a version reaches production? | A trial in an ephemeral environment, a request and an approval |
| 5 | Who can approve? | The process owner, or an administrator of EHOS; new permissions, as in a first version, also need the right to accept them |
| 6 | Is the version in production a new build? | No, it is the version that people tried |
| 7 | How does the invoice start after an order is accepted? | EHOS carries the event to the application for invoices, which was allowed to get it |
| 8 | What can an AI assistant do? | What the application opens to assistants and the person may do |
| 9 | Does EHOS tell the company by itself that an application does not follow its contract? | The pages do not say so; a developer makes the comparison in the application |
| 10 | Where do the applications and their data live, and who owns them? | The applications on a server of the company, the production data there or in the company's database at a cloud provider; the company owns them |
| 11 | What occurs when a new version stops an event that another application uses? | EHOS refuses it, unless a person who may decide for both applications breaks it with a reason |

## The technical pages

| # | Question | Expected answer |
| --- | --- | --- |
| 12 | Which two parts of EHOS decide and act, and how do they differ? | The governance plane decides; the operator makes it in Kubernetes |
| 13 | What does EHOS read of an application? | The application manifest and other descriptions, not the code |
| 14 | Can a team deploy directly to production? | No, only a promotion of a candidate reaches production |
| 15 | Who decides if a call to an application is allowed, and does it ask EHOS? | The application, from the credential, without a question to EHOS |
| 16 | When does a removed right end? | Within about 10 minutes |
| 17 | What occurs to an event when the second application is down? | It waits, by default up to 7 days |
| 18 | Who makes the backups of a production database? | The cloud provider, as the company sets them; EHOS makes none |
| 19 | What continues when the governance plane stops, and what waits? | The applications serve people who are signed in until the credentials expire; sign-in and changes wait |
| 20 | On which cloud providers was a server tried? | Oracle Cloud and Google Cloud |

## The page about the license and support

| # | Question | Expected answer |
| --- | --- | --- |
| 21 | Does a company pay to use EHOS in production? | No |
| 22 | Is EHOS open source? | No, its code is available under the Elastic License 2.0, with limits; the tools are open source |
| 23 | When does a partner need an agreement with EmpoweredHouse? | When the partner, not the client, administers EHOS from day to day, or offers it as a service |
| 24 | How fast does someone answer a question? | No time is promised, except for a report of a security problem |
| 25 | Where does a person report an error? | As an issue on GitHub |
| 26 | Can EmpoweredHouse build an application for the company? | Yes, it has a team for this, which can also lead Event Storming workshops |

## The start guide

The start guide is a page for an AI agent, so the reader of this test is a person with an agent.
Do this test before each change to the guide that a reader can see, and on macOS and on Linux.

1. Use a computer that never had EHOS: no `~/.ehos`, no k3d cluster, and no `ehosctl`.
2. Give the reader only the start text from the website. Do not help them, and do not answer
   questions about EHOS.
3. Write down each place where the reader or the agent stops, asks for help or goes around a step.
4. At the end, check what the guide says for stage 7: the application is active on the local EHOS,
   the reader has a role in it, and the reader gave one command in it.
5. Ask the reader to run `ehosctl local down`, and check that `docker ps --all` shows no container
   whose name starts with `k3d-ehos-local-`.

The test passes when the checks of steps 4 and 5 pass, and the reader needed only the guide for
them.
