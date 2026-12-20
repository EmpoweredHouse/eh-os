# Getting help with EHOS

This page says where to ask a question about EHOS, report a bug or propose a change. The people who
build EHOS read each of these places.

## Where do I ask?

| You want to | Go to |
| --- | --- |
| Ask how to do something, or share an idea | [GitHub Discussions](https://github.com/EmpoweredHouse/eh-os/discussions) |
| Report a bug | [A new issue](https://github.com/EmpoweredHouse/eh-os/issues/new/choose), with the form "Bug report" |
| Propose a function | [A new issue](https://github.com/EmpoweredHouse/eh-os/issues/new/choose), with the form "Feature request" |
| Report a vulnerability | Privately, as [SECURITY.md](SECURITY.md) says. Do not open a public issue |
| Read what the licenses allow | [Licensing EHOS](docs/licensing.md) |

Before you ask, search the discussions and the issues. Someone can have the same question.

## What to include

Each issue and each discussion is public. Remove tokens, passwords, sign-in and invitation links,
e-mail addresses, and the names of your company, your applications and your hosts. An edit does not
remove the text: GitHub keeps the earlier version. If you published a secret, change the secret
now.

- The versions in use. `ehosctl versions` shows the version of each EHOS component. Run it
  without `--json`, and remove the line `Installation:`, because it names your installation and its address.
- The cloud provider, if the question is about an installation on a server.
- The exact message that you see, and the command or the page that shows it.

## What support do you get?

EHOS is under the [Elastic License 2.0](LICENSE). Help in Discussions and in the issues
comes from the people who build EHOS and from the community, when they have time. No one promises a
time to answer.

## Next steps

- [README.md](README.md): what EHOS is, and how to start.
- [CONTRIBUTING.md](CONTRIBUTING.md): how to change EHOS yourself.
