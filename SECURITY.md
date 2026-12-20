# Security policy

EHOS decides who may act on a company's software, so a vulnerability in it is taken seriously.

## Reporting a vulnerability

Please do not open a public issue. Report it privately through
[GitHub's private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability)
on this repository, with the affected version or commit, the steps to reproduce, and the impact you
expect. If that form does not open, write to <security@empowered.house>.

You will get an acknowledgement within three working days and an assessment within ten. Fixes are
released as soon as they are ready, and reporters are credited unless they ask not to be.

## Supported versions

Only the latest release of EHOS gets fixes. A fix, a security fix too, comes in the next release,
usually a patch release. [The releases](https://github.com/EmpoweredHouse/eh-os/releases) list each version and
its notes. To get a fix, upgrade the installation to that release with `ehosctl`, as
[Installing EHOS on a server](docs/INSTALLING.md#looking-after-it) says.
