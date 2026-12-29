# Materials for the website

This folder holds the text and the pictures about EHOS that the team responsible for the website uses.
This page is for that team and for the people who keep the materials correct. Do not publish this page
or the other files at the top of this folder, except `start-prompt.txt` and `start-guide.md`.

## What is in the package

| Part | For whom | Publish it? |
| --- | --- | --- |
| [`story/`](story/the-problem.md): 6 pages, read in the order below | A person who owns or manages a company | Yes, except [the page about the license](#before-you-publish-the-page-about-the-license) |
| [`technical/`](technical/the-parts.md): 6 short pages | A technical partner of that company | Yes |
| [`start-prompt.txt`](start-prompt.txt): the text for the button **Copy prompt** | A person who starts with an AI coding agent | Yes, [as the text that the button copies](#the-button-copy-prompt) |
| [`start-guide.md`](start-guide.md): the instructions that this text points to | The AI coding agent of that person | Yes, at the address in the text |
| The pictures that the pages show, in [`docs/architecture/img/`](../architecture/img/) | The same readers | Yes, only those that a page shows |
| [`sources.yml`](sources.yml): the source of each statement | The people who keep the package correct | No |
| [`reader-test.md`](reader-test.md): questions for a new reader | The people who keep the package correct | No |

The order of the story:

1. [Why is company software expensive to run?](story/the-problem.md)
2. [What is EHOS?](story/the-idea.md)
3. [How does one process pass through EHOS?](story/one-process.md)
4. [What does a company get from EHOS?](story/what-a-company-gets.md)
5. [What does EHOS do today?](story/what-ehos-does-today.md)
6. [What may a company do with EHOS, and who helps?](story/license-and-support.md)

The order of the technical pages:

1. [Which parts does EHOS have?](technical/the-parts.md)
2. [How does a change reach production?](technical/a-change-to-production.md)
3. [How does EHOS control access?](technical/access.md)
4. [How do applications exchange events?](technical/events.md)
5. [Where are the data and the records?](technical/data-and-records.md)
6. [How is EHOS installed, and what occurs when it stops?](technical/installation-and-failure.md)

## Use the pages

- Each page of `story/` and `technical/` is Markdown. Its front matter has a title, a description
  and `visibility`. Publish only a page with `visibility: public`.
- Each picture is one SVG file with its fonts inside. It follows the light or the dark theme of the
  reader's device. Copy the picture with the page, and correct its path.
- Delete the comment at the start of each SVG file before you publish it. It names internal files.
- The fonts in the pictures have a license. Copy the two files `OFL-*.txt` with the pictures.
- You can change the style and the length. If you change what a sentence says about EHOS, ask for a
  check of the new sentence.

## The button "Copy prompt"

A visitor copies [`start-prompt.txt`](start-prompt.txt) into an AI coding agent on their own
computer, such as Claude Code or Codex. The text sends the agent to
[`start-guide.md`](start-guide.md). The agent then asks about one process of the company, and
generates an application for it. It shows the application to the visitor, and runs it on a complete
EHOS on that computer.

- Copy the whole of `start-prompt.txt`, with no change. Show the text beside the button, so that the
  visitor sees what they paste.
- Say what the visitor needs: macOS or Linux, Docker, and an AI coding agent that can run commands.
  The visitor needs no GitHub account.
- Publish the button after the code of EHOS is public. Before that, the address in the text answers
  404.
- If the website serves the guide at an address of its own, serve the file as plain text, and change
  the address in `start-prompt.txt`. Each change of the guide must then reach the website too.
- A change to `start-guide.md` on `main` reaches every visitor at once, and an agent follows it on
  their computer. Change the two files only through a pull request that was reviewed, never directly
  on `main`. If a release of `ehosctl` or of the application template changes a step, try the guide
  in an empty folder before you merge the change.

## Before you publish the page about the license

Do not publish [the page about the license](story/license-and-support.md) before all of these are true:

- a lawyer has confirmed the text about the license;
- the code of EHOS is public, because the page says that a person can read it and ask questions;
- the team of EHOS has approved the page.

Then do these steps:

1. Change `visibility` in the page from `hold` to `public`.
2. Add the links to the license and to the discussions. Add the links to the form for errors and to the
   private form for security problems.
3. Link the page from [What does EHOS do today?](story/what-ehos-does-today.md) and from
   [Which parts does EHOS have?](technical/the-parts.md). Until then, no other page links it.

## What EmpoweredHouse offers

EmpoweredHouse decided these points on 22 December 2026. The pages follow them:

- **Support:** there is no paid support for EHOS. A person reports an error as an issue, or asks in the
  discussions. EmpoweredHouse tries to correct an error as soon as possible, and promises no time.
- **Work for a client:** EmpoweredHouse has a team that builds a business process on EHOS. This
  includes Event Storming workshops.
- **Clients:** the pages name no client. A reference from a client goes on
  [empowered.house](https://empowered.house), not on these pages.

## What the pages do not say

The pages say only what EHOS does today. Do not add these promises, because they are not true today:

- EHOS finds by itself that an application does not follow its contract, or tells a person about it.
  Today a developer starts the comparison in the application.
- EHOS records that the process owner approved a contract. EHOS records the approval of a version.
- EHOS gives applications access to AI models, or applies the policies of a company.
- EHOS itself makes backups. The provider of a database outside the installation makes them. For
  production, this is the database to describe. EHOS makes no backup of a database on its own server.
- A database on Amazon RDS was tried with EHOS. The one that was tried is Google Cloud SQL.
- EHOS certifies an application, or makes a company comply with a standard.
- A record of EHOS or of an application cannot be changed.
- EHOS has a catalogue of ready applications.
- EmpoweredHouse answers a question or repairs an error within a promised time.
- EmpoweredHouse sells support for EHOS.
- An Enterprise license adds a function today. The edition exists, but no function is in it yet.

Do not publish these things:

- weak points of security, the threat model, or the results of a security test;
- links to issues, pull requests or decision records of eh-os, and paths or code from it, except in
  `start-guide.md`;
- the names of clients and their applications, also when a client agrees: use an example that is not real;
- prices and dates;
- the names of the parts that hold secrets and keys.

If a reader asks about security in detail, invite the reader to a conversation.

## Keep the package correct

The pages repeat facts from the documentation of EHOS, so they can become wrong when EHOS changes.
[`sources.yml`](sources.yml) names, for each statement, the page that it comes from and the concepts of
[`maturity.yml`](../architecture/maturity.yml) that it depends on.

- If you change a page of `docs/`, search for its path in `sources.yml`. Read each statement that
  names it, and correct the page of the package in the same pull request.
- If you add a statement, add its source. Each concept must be Built. If a concept is not, `note` says
  which part of it works today.
- No automatic check compares the text with its source. The review of a pull request does this.
