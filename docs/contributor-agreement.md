# Run the check of the contributor agreement

This page is for an owner of the EmpoweredHouse organization on GitHub. It tells how to connect
[CLA Assistant](https://cla-assistant.io/) to eh-os and how to keep the signatures. It also tells how
to publish a new version of the [contributor license agreement](../CLA.md) (CLA). If you want to sign the CLA,
read [CONTRIBUTING.md](../CONTRIBUTING.md#the-license-and-the-contributor-agreement).

CLA Assistant is a service that SAP runs. It reads who wrote each commit of a pull request. Then it
sets the status `license/cla` on the pull request: `success` when it found a signature for each
author, and `pending` when one is missing. GitHub blocks the merge on a `pending` status only when
`main` requires it.

The status is a help, not a proof: CLA Assistant can be wrong about who wrote a commit. So a
maintainer also [checks the authors](#check-the-authors-before-you-merge).

## Before you start

- You are an owner of the EmpoweredHouse organization.
- `CLA.md` on `main` has the text that contributors will sign. A later change of the text asks each
  contributor to sign again.
- eh-os is public. CLA Assistant ignores the pull requests of a private repository.

**Do not require `license/cla` before you saw it on a pull request.** If CLA Assistant sets no
status, GitHub blocks each pull request, and only an administrator can merge.

## Connect CLA Assistant

You can do step 1 before eh-os is public. Until you finish step 8, do not merge a pull request from a
person who did not sign.

1. On [gist.github.com](https://gist.github.com), create a public Gist with the exact text of
   `CLA.md` from `main`. Contributors sign the text of the Gist. The account that owns the Gist can
   change that text, so use an account with two-factor authentication.
2. Install the [CLA Assistant app](https://github.com/apps/cla-assistant) in the organization. Select
   **Only select repositories**, then eh-os. The app has no permission on the contents of the
   repository. It can read pull requests with their changes, comment on them and edit their description.
   It can also write statuses and Gists.
3. Sign in on [cla-assistant.io](https://cla-assistant.io/) and select **Configure CLA**.
4. Choose `EmpoweredHouse/eh-os` and the Gist. Then select **Link**.
5. Select the pencil icon of the linked repository. In the field "Specify usernames and source
   organizations to be exempt from signing the CLA", write `eh-os-release[bot]`. This App opens the
   pull request of a release, and a bot cannot sign. Leave the other fields empty.
6. Open a pull request from an account that did not sign. Its `license/cla` status is `pending`. Sign
   the CLA with that account. The status changes to `success`.
7. Under the "…" icon of the linked repository, select **Recheck PRs**. The pull requests that were
   open before step 4 then get their status.
8. In the settings of eh-os, edit the branch protection rule of `main`. Add `license/cla` to the
   required status checks, with the CLA Assistant app as its source.
9. [Remove the access of your account](#remove-the-access-of-your-account). Then push a commit to the
   pull request of step 6. If `license/cla` does not come back, make sure that the app is installed
   on eh-os. Until the status comes back, remove it from the required status checks, and do not merge
   a pull request from a person who did not sign.

An administrator can merge a pull request without the status. The branch protection does not hold for
administrators.

## Remove the access of your account

When you sign in on cla-assistant.io to configure eh-os, GitHub gives CLA Assistant a token of your
account. Remove it each time you finish there:

1. On GitHub, open **Settings**, then **Applications**.
2. Under **Authorized OAuth Apps**, revoke CLA Assistant.
3. Under **Authorized GitHub Apps**, revoke CLA Assistant if it is in the list.

Do not uninstall the app from the organization. The installed app sets the status.

## Decide who is exempt

Each person who writes a commit signs, also a founder or an employee. Only a bot of EmpoweredHouse is
exempt. When a new bot opens pull requests, add its exact name to the same field, and to
step 5 of this page. Do not use the wildcard `*`: it can exempt an account that is not yours.

## Check the authors before you merge

Do these checks on each pull request from outside the team, also when the status is `success`:

1. Open the list of commits. Each author must be a link to a GitHub account.
2. Each author must be the person who opened the pull request, or another person whom you asked. A
   commit of `eh-os-release[bot]` belongs only on a pull request that this App opened.
3. If a `Co-authored-by` line names another person, ask that person to sign the CLA too. CLA
   Assistant does not read these lines.

If a check fails, do not merge. Ask the author to correct the commit and to sign.

## Keep the signatures

SAP keeps the record of the signatures. A copy of your own is evidence if the service stops or loses
data. Do these steps each month, and before each new version of the CLA:

1. On cla-assistant.io, select the number in the **Contributors** column of eh-os.
2. Select **Complete History as CSV**.
3. Save the file in a private place that only the owners can open. It contains personal data. Do not
   commit it to a repository.
4. Compare the list with the last export. Look for a signature that you cannot explain.
5. Make sure that the exempt names are the ones on this page, and that the linked Gist is yours.
6. Make sure that the text of the Gist is equal to `CLA.md`.
7. [Remove the access of your account](#remove-the-access-of-your-account).

## Publish a new version of the CLA

A new version asks each contributor to sign again.

1. Export the signatures.
2. Merge the change of `CLA.md`.
3. Edit the same Gist, so that its text is equal to `CLA.md`. Do not make a new Gist: the signatures
   belong to the address of the old one.
4. Wait 2 minutes, because CLA Assistant can keep the old text for a short time.
5. On cla-assistant.io, select **Recheck PRs**. An open pull request keeps its old status until then.
6. Look at an open pull request. Its `license/cla` status is `pending` until its authors sign again.
7. [Remove the access of your account](#remove-the-access-of-your-account).

## When the status is wrong

| What you see | Cause | What to do |
| --- | --- | --- |
| `pending`, and the contributor signed | CLA Assistant did not update the status | Open the "recheck" link in the comment of CLA Assistant. |
| `pending`, and an author "seems not to be a GitHub user" | The email address of the commit belongs to no GitHub account | The author adds the address to their GitHub account, then opens the "recheck" link. |
| No `license/cla` status | The pull request is older than the link to the Gist, or CLA Assistant does not answer | Select **Recheck PRs** on cla-assistant.io. If it does not help, wait until the service answers. |

If a merge cannot wait for the service, an administrator can merge without the status. Do this only
when both conditions are true:

- Each other required check passed. The merge of an administrator skips them all.
- The last export has a signature of each author for the current version of the Gist, with no revoke
  date.

## Next steps

- Read [Licensing EHOS](licensing.md#what-does-the-contributor-license-agreement-cla-grant) for what
  the CLA grants.
- Read [the threat model](architecture/cross-cutting/threat-model.md) for what CLA Assistant can do
  with its access.

## Background

- [Why contributions come under a CLA](adr/0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)
- [Why the CLA grants rights to EmpoweredHouse alone](adr/0265-who-administers-ehos-day-to-day-decides-what-is-a-service-a-community-feature-stays-as-released-and-a-contribution-is-licensed-to-empoweredhouse-alone.md)
