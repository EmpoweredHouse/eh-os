# The map of the console

This page is for a person who changes the console. It lists each page, each action and each
section of the console, and gives the place of each in the console organised around its objects.
The words are those of the [glossary of eh-os](architecture/glossary.md). `docs/DESIGN.md`, "The
console's layout", says how a place looks. A test holds this page to the router and to the code.
The test fails on a `live` route, an event or a section with no row. It also fails on a row whose
route, event or section is gone. A page that a controller draws gets its row by hand. The router compiles some routes only in development, such as the graph
for developers at `/dev/graph`. An installation does not have them, so this page leaves them out.

## The places

The menu has at most 4 links: Home, Applications, People and Installation. The account box at the
bottom of the menu opens the account. Three objects have one row of tabs each:

| Object | Tabs |
| --- | --- |
| An application | Overview, Promotions, Environments, Previews, Access, Domains, Secrets, Logs, Settings |
| The installation | Overview, Environments, Templates, Resources, Domains, AI assistant clients, Empowered Intelligence, License, Second factor, Mail, Logs, Audit |
| The account | Roles, Profile, Sign-ins, Second factor, AI assistants, Credentials, Data sessions, Activity |

A place is written as a path: `Application › Secrets` is the Secrets tab of an application. A
sub-object has a page of its own. Under a tab of an application or of the installation, the page
keeps the header and the tabs of its object, and has its own line under the tabs: a link back,
its name, a switcher to its siblings where it has some, and its actions. These are the
sub-objects: an environment of an application, a shared environment, an environment template, a
resource, a promotion, a domain of a deployment, a person and an agent.
`(Environment)` after a place names the board of the canvas that draws it.

The canvas is
[EHOS console redesign](https://claude.ai/artifact/Qc2NzQWdMzZBA1BCqftaM5), for the organisation
only. The address of a page starts with its object and its tab, such as `/installation/audit`. Each
earlier address sends the browser to the new one (D-230).

## Pages

| Route | LiveView | Place |
| --- | --- | --- |
| `/` | `EhosWeb.PageController` | Home, with the cards "For you" and "Your applications" (Main), led by "No license is in force" while the installation waits for a license. A person without the console gets the page "Your applications" alone (No-console). |
| `/account/profile` | `EhosWeb.PersonLive.Settings` | Account › Profile, with the name, the email, the password, the GitHub accounts and the theme (Account-Profile). |
| `/account/sign-ins` | `EhosWeb.MySignInsLive` | Account › Sign-ins, with the terminals and the AI assistants (Account-Sign-ins). |
| `/account/second-factor` | `EhosWeb.PersonLive.Settings.SecondFactors` | Account › Second factor, with the phones and passkeys, a new phone, a new passkey and new recovery codes. It opens only after a recent sign-in. |
| `/account/second-factor/:token` | `EhosWeb.PersonLive.Settings.SecondFactors` | Account › Second factor, after the link that EHOS mails before a first second factor. The link shows that the person opens their mailbox. |
| `/account/profile/confirm-email/:token` | `EhosWeb.PersonLive.Settings` | Account › Profile, led by the card that confirms a change of email address. The link in each confirmation email opens it. |
| `/account/profile/theme` | `EhosWeb.SystemSettingsLive` | Account › Profile, the row "Theme" alone. This page asks for no recent sign-in (Account-Profile). |
| `/people` | `EhosWeb.PeopleLive` | People, with search (People). `?edit=` becomes the page of a person (Person), and `?new` the form "Invite" in the head of the card. |
| `/applications` | `EhosWeb.ApplicationsLive` | Applications, with "Register an application" in the head of the card (Applications). |
| `/applications/:name` | `EhosWeb.ApplicationLive` | Application › Overview, with the tabs of the application (Application). |
| `/applications/:name/promotions` | `EhosWeb.PromotionsLive` | Application › Promotions: the versions, each with its step and its menu "Actions", and the latest promotions (Builds, Releases). |
| `/applications/:name/promotions/deploy` | `EhosWeb.DeployLive` | Application › Promotions, "Try in a preview", which opens in its place (Builds, Builds-refused). |
| `/applications/:name/environments` | `EhosWeb.ApplicationEnvironmentsLive` | Application › Environments (Environments). |
| `/applications/:name/environments/:environment` | `EhosWeb.ApplicationEnvironmentLive` | The page of an environment of the application, under Application › Environments, with a switcher in its line under the tabs (Environment). |
| `/applications/:name/previews` | `EhosWeb.ApplicationPreviewsLive` | Application › Previews (Previews). |
| `/applications/:name/access` | `EhosWeb.ApplicationAccessLive` | Application › Access, the roles and their versions (Access). |
| `/applications/:name/domains` | `EhosWeb.ApplicationDomainsLive` | Application › Domains, the card "Domains" with the domains of this application only (Domains). |
| `/applications/:name/secrets` | `EhosWeb.ApplicationSecretsLive` | Application › Secrets. `?environment=` picks the environment of the secrets (Secrets). |
| `/applications/:name/logs` | `EhosWeb.LogsLive` | Application › Logs (Logs). |
| `/applications/:name/promotions/:id` | `EhosWeb.PromotionsLive` | The page of a promotion, from Application › Promotions and from Home › For you (Promotion, Promotion-open, Promotion-blocked, Promotion-decided). |
| `/applications/:name/settings` | `EhosWeb.DeploymentTrustsLive` | Application › Settings, the card "Trusted repositories" (Settings). |
| `/applications/:name/deployments/:id/graph` | `EhosWeb.DeploymentGraphLive` | The page "Contracts of" a domain, under Application › Environments, with a link back to its environment. The page of an environment and the panel of the map link to it (Domain). |
| `/promotions` | `EhosWeb.WaitingPromotionsLive` | Home › For you, the full list with the agreements already given, from the foot of For you on Home. Each agreement that waits opens a review page (Agreement, Agreement-preview). |
| `/deploy` | `EhosWeb.DeployLive` | "Deploy an image by hand", from the foot of the card of Application › Promotions, for a person who names no application first. |
| `/installation/environments` | `EhosWeb.EnvironmentsLive` | Installation › Environments (Platform-Environments). `?new` opens the form "New environment" in the head of the card. The ephemeral environments of one application also show on Application › Environments (Environments). |
| `/installation/environments/:name` | `EhosWeb.EnvironmentLive` | The page of a shared environment, under Installation › Environments, with a switcher in its line under the tabs (Platform-Environment). |
| `/landscape` | `EhosWeb.LandscapeLive` | The map of production, from the page of an environment, with no link in the menu (Landscape). |
| `/environments/:name/landscape` | `EhosWeb.LandscapeLive` | The map of the environment named. The switcher in its header picks another environment (Landscape). |
| `/installation/templates` | `EhosWeb.TemplatesLive` | Installation › Templates (Templates). |
| `/installation/templates/new` | `EhosWeb.TemplatesLive` | Installation › Templates, the form "New environment template" in the head of the card. |
| `/installation/templates/:name` | `EhosWeb.TemplatesLive` | The page of an environment template, under Installation › Templates, with a switcher in its line under the tabs (Template). |
| `/installation/templates/:name/edit` | `EhosWeb.TemplatesLive` | The page of an environment template, "Change" on its card "General" (Template). |
| `/installation/resources` | `EhosWeb.ResourcesLive` | Installation › Resources (Resources). `?classify=` opens the form that sets the class of a resource in the head of the card. |
| `/installation/resources/:name` | `EhosWeb.ResourceLive` | The page of a resource, under Installation › Resources, with a switcher in its line under the tabs (Resource). |
| `/installation` | `EhosWeb.InstallationLive` | Installation › Overview (Installation). |
| `/installation/mail` | `EhosWeb.InstallationMailLive` | Installation › Mail (Inst-Mail). |
| `/installation/domains` | `EhosWeb.InstallationDomainLive` | Installation › Domains, the card "DNS records of the installation" (Inst-Domains). |
| `/installation/domains/applications` | `EhosWeb.DomainsLive` | The page "Domains of applications" under Installation › Domains, which links to it, with the domains of all applications (Inst-Domains). |
| `/domains/:name` | `EhosWeb.DomainLive` | The row of a domain on Application › Domains or on the domains of all applications, opened, with its DNS record (Domains). |
| `/installation/assistant-clients` | `EhosWeb.AssistantClientsLive` | Installation › AI assistant clients (Inst-Assistants). |
| `/installation/empowered-intelligence` | `EhosWeb.EiRecipientsLive` | Installation › Empowered Intelligence. |
| `/installation/license` | `EhosWeb.LicenseLive` | Installation › License. |
| `/installation/second-factor` | `EhosWeb.SecondFactorRequirementLive` | Installation › Second factor. |
| `/bindings` | `EhosWeb.BindingsLive` | Application › Access for the role bindings in an application (Access, Access-0). The page of a person lists the role bindings of that person (Person). |
| `/bindings/:principal` | `EhosWeb.BindingsLive` | The page of a person, its card "Roles", with People in its path (Person). For an agent, the page of the agent (Principal). `/people?edit=` holds the name and the card "Sign-in" of the same person. |
| `/account/roles` | `EhosWeb.MyRolesLive` | Account › Roles, with your agents (Account-Roles). |
| `/account/activity` | `EhosWeb.MyActivityLive` | Account › Activity, the card of the audit record narrowed to you (Account-Activity). |
| `/account/assistants` | `EhosWeb.MyAssistantsLive` | Account › AI assistants (Account-Assistants). It links to Account › Sign-ins for the AI assistants signed in as you. |
| `/account/data-sessions` | `EhosWeb.MyDataSessionsLive` | Account › Data sessions (Account-Data). |
| `/account/profile/github` | `EhosWeb.GitHubAccountsLive` | Account › Profile, the row "GitHub", and the row "GitHub" on the page of a person (Account-GitHub). |
| `/account/credentials` | `EhosWeb.CredentialsLive` | Account › Credentials (Account-Credentials). |
| `/ehos-yaml` | `EhosWeb.EhosYamlLive` | The page "Check an ehos.yaml", from "Your applications" on Home and from "Register an application" on Applications (EhosYaml). |
| `/installation/audit` | `EhosWeb.AuditLive` | Installation › Audit, with the place and the decision as filters (Audit). Application › Overview opens it narrowed to the application (Audit-app). |
| `/installation/logs` | `EhosWeb.PlatformLogsLive` | Installation › Logs, the same card as Application › Logs (Inst-Logs). |
| `/installation/logs/security` | `EhosWeb.SecurityLogsLive` | Installation › Logs, with "Security" picked above the card: the same card, of the security logs (Inst-Logs). |
| `/people/log-in` | `EhosWeb.PersonLive.Login` | Stays as it is. A person who is not signed in sees it, without the menu. |
| `/people/reauthenticate` | `EhosWeb.PersonLive.Login` | Stays as it is, as the sign-in page. |
| `/people/log-in/:token` | `EhosWeb.PersonLive.Confirmation` | Stays as it is, as the sign-in page. |
| `/people/second-factor` | `EhosWeb.PersonLive.SecondFactor` | Stays as it is, as the sign-in page. |
| `/people/reset-password` | `EhosWeb.PersonLive.ForgotPassword` | Stays as it is, as the sign-in page. |
| `/oauth/authorize` | `EhosWeb.SignInController` | Stays as it is: the consent of a person when an application or an AI assistant signs them in. |
| `/oauth/authorize/continue` | `EhosWeb.SignInController` | Stays as it is: the link back to the application after sign-in. |
| `/oauth/end_session` | `EhosWeb.SignInController` | Stays as it is: the question before an application signs a person out. |
| `/oauth/end_session/done` | `EhosWeb.SignInController` | Stays as it is: the page after an application signs a person out. |

## Actions

An action is an event that the code of the console sends: `phx-click`, `phx-submit`, `phx-change`
or `JS.push`. The module is the one whose code sends the event.

| Event | Module | Does | Place |
| --- | --- | --- | --- |
| `lv:clear-flash` | `EhosWeb.CoreComponents` | Closes a flash message. | Every page, the notices (Notices). |
| `close_enterprise_warning` | `EhosWeb.EnterpriseWarning` | Closes the warning before the Enterprise license ends, for this person, until the next threshold; refused in the last 7 days and on the day of the lapse. | Every page of the console but License, the banner at the top (Notices). |
| `start_phone` | `EhosWeb.PersonLive.Settings.SecondFactors` | Shows the QR code and the key of a new phone. | Account › Second factor, the button "Add a phone" or "Add another phone" in the head of the list. |
| `add_phone` | `EhosWeb.PersonLive.Settings.SecondFactors` | Adds the phone with a code from its app, and shows the recovery codes once with the first second factor. | Account › Second factor, the form of a new phone. |
| `start_passkey` | `EhosWeb.PersonLive.Settings.SecondFactors` | Shows the form of a new passkey, with the warning about a shared account of a computer. | Account › Second factor, the button "Add a passkey" in the head of the list. |
| `passkey_options` | `EhosWeb.PersonLive.Settings.SecondFactors` | Gives the browser the challenge of a new passkey, which the page keeps. | Account › Second factor, "Add passkey" in the form of a new passkey. |
| `add_passkey` | `EhosWeb.PersonLive.Settings.SecondFactors` | Adds the passkey that the browser made, and shows the recovery codes once with the first second factor. | Account › Second factor, the form of a new passkey, after the device asked for a fingerprint, a face or a PIN. |
| `passkey_failed` | `EhosWeb.PersonLive.Settings.SecondFactors` | Says why the browser made no passkey. | Account › Second factor, the form of a new passkey. |
| `mail_link` | `EhosWeb.PersonLive.Settings.SecondFactors` | Mails the person a link that shows they open their mailbox, before a first second factor. | Account › Second factor, the notice above an empty list. |
| `use_code` | `EhosWeb.PersonLive.Settings.SecondFactors` | Checks a code from a people manager that shows the person opens their mailbox, before a first second factor. | Account › Second factor, the form "Code for your mailbox" in the notice above an empty list. |
| `edit_name` | `EhosWeb.PersonLive.Settings.SecondFactors` | Opens the form that names a phone or a passkey again. | Account › Second factor, "Rename" in the row of a factor. |
| `rename` | `EhosWeb.PersonLive.Settings.SecondFactors` | Names a phone or a passkey again. | Account › Second factor, the form that "Rename" opens. |
| `cancel` | `EhosWeb.PersonLive.Settings.SecondFactors` | Closes the form of a new phone, of a new passkey or of a name, and changes nothing. | Account › Second factor, "Cancel" in either form. |
| `remove` | `EhosWeb.PersonLive.Settings.SecondFactors` | Removes a phone or a passkey, after a confirmation, and signs out the other sessions. | Account › Second factor, "Remove phone" or "Remove passkey" in the row of a factor. |
| `new_recovery_codes` | `EhosWeb.PersonLive.Settings.SecondFactors` | Makes new recovery codes, shows them once, and ends the old ones. | Account › Second factor, the foot of the list. |
| `end_data_session` | `EhosWeb.DataSessionComponents` | Ends a data session. | The page of an environment, the card "Data sessions" (Environment). Account › Data sessions (Account-Data). |
| `parked` | `EhosWeb.EnvironmentComponents` | Delivers a parked message again, or drops it. | The card "Parked messages" on the page of an environment and of a shared environment (Environment, Platform-Environment). |
| `shown` | `EhosWeb.EnvironmentComponents` | Tells the page whether the browser shows its tab: when the page opens, after a reconnect, and when it changes. A page in a hidden tab reads nothing from the cluster. | Sent by the browser, not by a person, on the page of an environment and of a shared environment (Environment, Platform-Environment). |
| `choose_removal` | `EhosWeb.EnvironmentComponents` | Opens the typed removal of an ephemeral environment. | Application › Environments, the row of a preview (Environments). |
| `choose_removal` | `EhosWeb.ApplicationLive.Versions` | Opens the typed removal of an ephemeral environment. | Application › Promotions, the menu "Actions" of the row of a build that runs in a preview (Builds). |
| `remove_environment` | `EhosWeb.EnvironmentComponents` | Removes an ephemeral environment after its name is typed. | The same typed removal. |
| `cancel_removal` | `EhosWeb.EnvironmentComponents` | Closes the typed removal. | The same typed removal. |
| `filter_builds` | `EhosWeb.ApplicationLive.Versions` | Shows the builds of one ref. | Application › Promotions, the branch select in the head of the card (Builds). |
| `filter_audit` | `EhosWeb.AuditLive` | Shows the decisions in one place, or the refusals only. | Installation › Audit, the place and the decision as selects in the head of the card (Audit). |
| `agree` | `EhosWeb.ApplicationLive.Environment` | Agrees that another application signs people in with this one. | The page of an environment, the card "Agreements" (Environment). |
| `withdraw` | `EhosWeb.ApplicationLive.Environment` | Withdraws that sign-in agreement. | The page of an environment, the card "Agreements" (Environment). |
| `set_secret` | `EhosWeb.ApplicationLive.Secrets` | Sets a secret of an environment. | Application › Secrets, "Set a secret" in the head of the card (Secrets). |
| `delete_secret` | `EhosWeb.ApplicationLive.Secrets` | Deletes a secret of an environment. | Application › Secrets, the row of the secret (Secrets). |
| `set_default` | `EhosWeb.ApplicationLive.Secrets` | Sets a secret that an environment template gives the previews. | Application › Previews, the card "Secrets in previews" (Previews). |
| `delete_default` | `EhosWeb.ApplicationLive.Secrets` | Deletes a secret that an environment template gives the previews. | Application › Previews, the card "Secrets in previews" (Previews). |
| `agree_caller` | `EhosWeb.ApplicationLive.ServiceAgreements` | Agrees that an application calls this utility service. | The page of an environment, the card "Agreements" (Environment). |
| `withdraw_caller` | `EhosWeb.ApplicationLive.ServiceAgreements` | Withdraws the agreement with a caller. | The page of an environment, the card "Agreements" (Environment). |
| `agree_side` | `EhosWeb.ApplicationLive.ServiceAgreements` | Agrees to the hosts a utility service reaches for this application. | The page of an environment, the card "Agreements" (Environment). |
| `withdraw_side` | `EhosWeb.ApplicationLive.ServiceAgreements` | Withdraws the agreement to those hosts. | The page of an environment, the card "Agreements" (Environment). |
| `set_service_entry` | `EhosWeb.ApplicationLive.ServiceEntries` | Copies a utility service into the previews of an environment template. | Application › Previews, the card of the environment template (Previews-12). |
| `remove_service_entry` | `EhosWeb.ApplicationLive.ServiceEntries` | Removes that copy. | Application › Previews, the card of the environment template (Previews-12). |
| `set_role_entry` | `EhosWeb.ApplicationLive.TemplateEntries` | Sets a role entry of an environment template. | Application › Previews, the card of the environment template (Previews-12). |
| `remove_role_entry` | `EhosWeb.ApplicationLive.TemplateEntries` | Removes a role entry. | Application › Previews, the card of the environment template (Previews-12). |
| `agree_template_people` | `EhosWeb.ApplicationLive.TemplateEntries` | Agrees how far previews from an environment template read the people: whose people they list, and whether they check capabilities. | Application › Previews, the card of the environment template (Previews-12). |
| `withdraw_template_people` | `EhosWeb.ApplicationLive.TemplateEntries` | Withdraws that standing people agreement. | Application › Previews, the card of the environment template (Previews-12). |
| `validate` | `EhosWeb.ApplicationsLive` | Checks the manifest file that a person chose. | Applications, the form "Register an application" (Applications). |
| `upload` | `EhosWeb.ApplicationsLive` | Registers an application from its manifest. | Applications, the form "Register an application" (Applications). |
| `search` | `EhosWeb.ApplicationsLive` | Shows only the applications whose name holds the text typed. | Applications, the search in the head of the card, past 8 rows (Applications). |
| `allow` | `EhosWeb.AssistantClientsLive` | Allows a known AI assistant client. | Installation › AI assistant clients, the row of the client (Inst-Assistants). |
| `draft` | `EhosWeb.AssistantClientsLive` | Checks the form of another client while a person types. | Installation › AI assistant clients, "List another client" (Inst-Assistants). |
| `add` | `EhosWeb.AssistantClientsLive` | Lists another AI assistant client by its address. | Installation › AI assistant clients, "List another client" (Inst-Assistants). |
| `remove` | `EhosWeb.AssistantClientsLive` | Removes a listed client. | Installation › AI assistant clients, the row of the client (Inst-Assistants). |
| `search` | `EhosWeb.EiRecipientsLive` | Shows only the applications whose name holds the text typed. | Installation › Empowered Intelligence, the search in the head of the card "What applications let out", past 8 rows. |
| `start_recipient` | `EhosWeb.EiRecipientsLive` | Opens the form of a new recipient. | Installation › Empowered Intelligence, "Add a recipient" in the head of the card "Recipients". |
| `add_recipient` | `EhosWeb.EiRecipientsLive` | Adds a recipient with its first key, and shows the key file one time. | Installation › Empowered Intelligence, the form of a new recipient. |
| `start_key` | `EhosWeb.EiRecipientsLive` | Opens the form of a new key. | Installation › Empowered Intelligence, "Add a key" on the row of the recipient. |
| `add_key` | `EhosWeb.EiRecipientsLive` | Adds a key to a recipient, and shows the key file one time. | Installation › Empowered Intelligence, the form of a new key. |
| `done` | `EhosWeb.EiRecipientsLive` | Closes the form, or the key file, which the page then forgets. | Installation › Empowered Intelligence, "Done" under the key file, and "Cancel" in a form. |
| `remove_key` | `EhosWeb.EiRecipientsLive` | Removes a key of a recipient. | Installation › Empowered Intelligence, "Remove key" beside the key. |
| `accept_key` | `EhosWeb.EiRecipientsLive` | Takes the pseudonym key that the role `ei` offers, with new pseudonyms for every recipient. | Installation › Empowered Intelligence, the notice that the key changed. |
| `remove_recipient` | `EhosWeb.EiRecipientsLive` | Removes a recipient with its keys. | Installation › Empowered Intelligence, "Remove recipient" on the row of the recipient. |
| `validate` | `EhosWeb.LicenseLive` | Shows the license file a person chose. | Installation › License, "Install a license". |
| `install` | `EhosWeb.LicenseLive` | Checks the license file and installs the license. | Installation › License, "Install a license". |
| `register` | `EhosWeb.LicenseLive` | Registers the installation with the license server, and shows the address and the code to enter there. | Installation › License, "License server" while no license is in force, and "Register again" under "Advanced". |
| `refresh` | `EhosWeb.LicenseLive` | Sends the report to the license server now, and keeps the licenses and revocations it answers. | Installation › License, "Check now" under "Advanced". |
| `open_enterprise_page` | `EhosWeb.LicenseLive` | Signs the address of the license server's page to ask for Enterprise, which the tab that "Ask for Enterprise" opened then shows. | Installation › License, "Enterprise". |
| `enterprise_page_returned` | `EhosWeb.LicenseLive` | When the person comes back to the console's tab within the hour after "Ask for Enterprise", sends a report once, so a request sent there shows. | Installation › License, "Enterprise". |
| `enterprise_tab_blocked` | `EhosWeb.LicenseLive` | Says that the browser blocked the tab of "Ask for Enterprise", and what to do; EHOS signs nothing. | Installation › License, "Enterprise". |
| `require` | `EhosWeb.SecondFactorRequirementLive` | Requires a second factor of every person from the day chosen, or moves the day. | Installation › Second factor, the form of the day. |
| `turn_off` | `EhosWeb.SecondFactorRequirementLive` | Turns the requirement of a second factor off, after a question. | Installation › Second factor, while a day is set. |
| `draft` | `EhosWeb.BindingsLive` | Updates the roles offered while a person fills the form. | The form "Give a role" on Application › Access and on the page of a person (Access, Person). |
| `bind` | `EhosWeb.BindingsLive` | Gives a role, or extends a role binding that ends. | "Give a role", and "Extend" on the row of a role binding (Access, Person). |
| `unbind` | `EhosWeb.BindingsLive` | Takes a role binding away. | The row of a role binding on Application › Access and on the page of a person (Access, Person). |
| `search` | `EhosWeb.BindingsLive` | Shows only the people and agents whose name holds the text typed. | The list of role bindings, the search in the head of the card, past 8 rows (Access). |
| `issue` | `EhosWeb.CredentialsLive` | Issues a credential. | Account › Credentials, "Issue" (Account-Credentials). |
| `validate` | `EhosWeb.DeployLive` | Checks the form of a deployment while a person fills it. | Application › Promotions, "Try in a preview" (Builds). |
| `preview` | `EhosWeb.DeployLive` | Shows what a deployment changes before it starts. | Application › Promotions, "Try in a preview", the comparison (Builds, Builds-refused). |
| `validate-upload` | `EhosWeb.DeployLive` | Checks a manifest file for a deployment by hand. | Application › Promotions, "Deploy an image by hand" in the foot of the card. |
| `preview-upload` | `EhosWeb.DeployLive` | Shows what a deployment by hand changes. | Application › Promotions, "Deploy an image by hand". |
| `deploy` | `EhosWeb.DeployLive` | Starts the deployment. | Application › Promotions, "Try in a preview", "Deploy" (Builds). |
| `cancel` | `EhosWeb.DeployLive` | Goes back from the comparison to the form. | Application › Promotions, "Try in a preview" (Builds). |
| `validate` | `EhosWeb.DeploymentTrustsLive` | Checks the form of a trusted repository. | Application › Settings, "Trust a repository" (Settings). |
| `trust` | `EhosWeb.DeploymentTrustsLive` | Trusts a repository to deploy. | Application › Settings, "Trust a repository" (Settings). |
| `untrust` | `EhosWeb.DeploymentTrustsLive` | Stops the trust in a repository. | Application › Settings, the row of the repository (Settings). |
| `remove` | `EhosWeb.DomainLive` | Removes a domain of an application. | Application › Domains, the row of the domain (Domains). |
| `draft` | `EhosWeb.DomainsLive.Mappings` | Checks the domain while a person types it. | "Map a domain" on Application › Domains and on the domains of all applications (Domains, Inst-Domains). |
| `map` | `EhosWeb.DomainsLive.Mappings` | Maps a domain to an application in an environment. | "Map a domain" on Application › Domains and on the domains of all applications (Domains, Inst-Domains). |
| `typed` | `EhosWeb.EhosYamlLive` | Keeps the text that a person pastes. | Check an ehos.yaml (EhosYaml). |
| `check` | `EhosWeb.EhosYamlLive` | Checks the pasted ehos.yaml. | Check an ehos.yaml (EhosYaml). |
| `validate-upload` | `EhosWeb.EhosYamlLive` | Checks the chosen file before the upload. | Check an ehos.yaml (EhosYaml). |
| `check-upload` | `EhosWeb.EhosYamlLive` | Checks the uploaded ehos.yaml. | Check an ehos.yaml (EhosYaml). |
| `extend` | `EhosWeb.EnvironmentLive` | Extends the life of an ephemeral environment. | The page of an environment, "Keep 7 days" in its header (Environment). Home › For you, "Extend" on an ephemeral environment in the last quarter of its life, which leads to that page (Main). |
| `quota` | `EhosWeb.EnvironmentLive` | Sets the quota and the limits of a shared environment. | The page of a shared environment, the card "Quota and limits" (Platform-Environment). |
| `bind_default` | `EhosWeb.EnvironmentLive` | Sets the default resource of a shared environment. | The page of a shared environment, the card "Databases" (Platform-Environment). |
| `bind_application` | `EhosWeb.EnvironmentLive` | Binds a resource to one application there. | The page of a shared environment, the card "Databases" (Platform-Environment). |
| `unbind` | `EhosWeb.EnvironmentLive` | Gives a resource binding back. | The page of a shared environment, the card "Databases", "Give back" (Platform-Environment). |
| `data_dropped` | `EhosWeb.EnvironmentLive` | Records that the data of a given-back resource binding is dropped. | The page of a shared environment, the card "Databases", after "Give back" (Platform-Environment). |
| `remove` | `EhosWeb.EnvironmentLive` | Removes a shared environment after its name is typed. | The page of a shared environment, the card "Remove" (Platform-Environment). |
| `validate` | `EhosWeb.EnvironmentsLive` | Checks the form of a new environment. | Installation › Environments, "New environment" in the head of the card (Platform-Environments). |
| `create` | `EhosWeb.EnvironmentsLive` | Creates an environment. | Installation › Environments, "New environment" (Platform-Environments). |
| `older` | `EhosWeb.GitHubAccountsLive` | Shows the next page of one's linked GitHub accounts. | Account › Profile, the row "GitHub" (Account-GitHub). |
| `remove` | `EhosWeb.GitHubAccountsLive` | Removes a linked GitHub account. | Account › Profile, the row "GitHub" (Account-GitHub). |
| `check` | `EhosWeb.InstallationDomainLive` | Checks the DNS records of the installation now. | Installation › Domains, "Check now" (Inst-Domains). |
| `provider` | `EhosWeb.InstallationDomainLive` | Shows the names and values of the DNS records as a DNS provider takes them. | Installation › Domains, "Names and values as" in the head of the card (Inst-Domains). |
| `mail_agree` | `EhosWeb.InstallationMailLive` | Agrees that an application sends mail. | Installation › Mail (Inst-Mail). The page of an environment, the card "Agreements" (Environment). |
| `mail_withdraw` | `EhosWeb.InstallationMailLive` | Withdraws the agreement to send mail. | Installation › Mail (Inst-Mail). The page of an environment, the card "Agreements" (Environment). |
| `environment` | `EhosWeb.LandscapeLive` | Picks the environment that the map shows. | The map, the switcher in its header (Landscape). |
| `filter` | `EhosWeb.LogsPage` | Reads the lines that match a filter. | The card of logs on Application › Logs and Installation › Logs (Logs, Inst-Logs). |
| `follow` | `EhosWeb.LogsPage` | Shows each new line as it comes. | The card of logs, "Follow" (Logs, Inst-Logs). |
| `stop` | `EhosWeb.LogsPage` | Stops following. | The card of logs, "Stop following" (Logs, Inst-Logs). |
| `older` | `EhosWeb.LogsPage` | Reads older lines. | The foot of the card of logs (Logs, Inst-Logs). |
| `older` | `EhosWeb.MyActivityLive` | Reads older decisions. | Account › Activity, the foot of the card (Account-Activity). |
| `end_assistant_sign_in` | `EhosWeb.PersonLive.Settings.SignIns` | Ends the sign-in of an AI assistant. | Account › Sign-ins, "End" on the row of the assistant (Account-Sign-ins). |
| `create_agent` | `EhosWeb.MyRolesLive` | Makes an agent. | Account › Roles, "New agent" in the head of the card "Your agents" (Account-Roles). |
| `invite` | `EhosWeb.PeopleLive` | Invites a person. | People, "Invite" in the head of the card (People). |
| `confirm_invite` | `EhosWeb.PeopleLive` | Confirms the invitation, as its second step. | People, "Invite" (People). |
| `resend_invitation` | `EhosWeb.PeopleLive` | Sends the invitation again. | The page of a person, the card "Sign-in" (Person). |
| `rename` | `EhosWeb.PeopleLive` | Changes the name of a person. | The page of a person, "Rename" in its header (Person). |
| `enable` | `EhosWeb.PeopleLive` | Enables a disabled person. | The page of a person, the card "Sign-in" (Person). |
| `reset_password` | `EhosWeb.PeopleLive` | Sends a link to set a new password. A person who has not joined gets a new invitation link, and the button says "Send invitation again". | The page of a person, the card "Sign-in" (Person). |
| `sign_out_terminals` | `EhosWeb.PeopleLive` | Signs a person out on every terminal. | The page of a person, the card "Sign-in" (Person). |
| `give_mailbox_code` | `EhosWeb.PeopleLive` | Gives a person a code in place of a lost mailbox, and shows it once. | The page of a person, the card "Sign-in", "Give code" (Person). |
| `remove_second_factors` | `EhosWeb.PeopleLive` | Removes every second factor of a person, after a lost phone, and ends their sessions. | The page of a person, the card "Second factor", "Remove second factors" (Person). |
| `count_again` | `EhosWeb.PeopleLive` | Lets a person enter the codes of their second factor again, after too many wrong codes. | The page of a person, the card "Second factor", "Allow codes again" (Person). |
| `give_second_factor_code` | `EhosWeb.PeopleLive` | Gives a person a code for a new password and their first second factor, where EHOS sends no mail, and shows it once. | The page of a person, the card "Second factor", "Give code" (Person). |
| `disable` | `EhosWeb.PeopleLive` | Disables a person. | The page of a person, the card "Sign-in" (Person). |
| `search` | `EhosWeb.PeopleLive` | Shows only the people whose name or email holds the text typed. | People, the search in the head of the card, past 8 rows (People). |
| `agree` | `EhosWeb.PeopleLive` | Agrees how far an application reads the people: whose people it lists, and whether it checks capabilities. | The page of an environment, the card "Agreements" (Environment). |
| `withdraw` | `EhosWeb.PeopleLive` | Withdraws that agreement. | The page of an environment, the card "Agreements" (Environment). |
| `validate` | `EhosWeb.PersonLive.Confirmation` | Checks the form of an invited person. | Stays on the sign-in page. |
| `join` | `EhosWeb.PersonLive.Confirmation` | Accepts the invitation. | Stays on the sign-in page. |
| `submit` | `EhosWeb.PersonLive.Confirmation` | Signs in with the link. | Stays on the sign-in page. |
| `passkey_options` | `EhosWeb.PersonLive.Confirmation` | Gives the browser a challenge for the person's passkey, which stands for the code. | Stays on the sign-in page. |
| `passkey_failed` | `EhosWeb.PersonLive.Confirmation` | Says why the browser used no passkey. | Stays on the sign-in page. |
| `submit` | `EhosWeb.PersonLive.ForgotPassword` | Asks for a link to set a new password. | Stays on the sign-in page. |
| `submit_magic` | `EhosWeb.PersonLive.Login` | Asks for a sign-in link by email. | Stays on the sign-in page. |
| `submit_password` | `EhosWeb.PersonLive.Login` | Signs in with a password. | Stays on the sign-in page. |
| `passkey_options` | `EhosWeb.PersonLive.Login` | Gives the browser a challenge for any passkey of this console, which signs in alone. | Stays on the sign-in page. |
| `passkey_failed` | `EhosWeb.PersonLive.Login` | Says why the browser used no passkey. | Stays on the sign-in page. |
| `passkey_options` | `EhosWeb.PersonLive.SecondFactor` | Gives the browser a challenge for the person's passkey, after their password. | Stays on the sign-in page. |
| `passkey_failed` | `EhosWeb.PersonLive.SecondFactor` | Says why the browser used no passkey. | Stays on the sign-in page. |
| `update_name` | `EhosWeb.PersonLive.Settings.Profile` | Changes your name. | Account › Profile, the row "Name" (Account-Profile). |
| `validate_email` | `EhosWeb.PersonLive.Settings.Profile` | Checks a new email while you type it. | Account › Profile, the row "Email" (Account-Profile). |
| `update_email` | `EhosWeb.PersonLive.Settings.Profile` | Asks to change your email. EHOS mails a link to the old address and to the new address. | Account › Profile, the row "Email" (Account-Profile). |
| `confirm_email_code` | `EhosWeb.PersonLive.Settings.Profile` | Confirms a change of your email with a code from a people manager, in place of the old mailbox. | Account › Profile, the row "Email", while a change waits (Account-Profile). |
| `confirm_email` | `EhosWeb.PersonLive.Settings.Profile` | Confirms a change of your email from the mailbox whose link opened the page. | Account › Profile, the card "Confirm the change of your email address" (Account-Profile). |
| `validate_password` | `EhosWeb.PersonLive.Settings.Profile` | Checks a new password while you type it. | Account › Profile, the row "Password" (Account-Profile). |
| `update_password` | `EhosWeb.PersonLive.Settings.Profile` | Changes your password. | Account › Profile, the row "Password" (Account-Profile). |
| `sign_out_terminal` | `EhosWeb.PersonLive.Settings.SignIns` | Signs out one terminal. | Account › Sign-ins, "Sign out" on the row of the terminal (Account-Sign-ins). |
| `request` | `EhosWeb.PromotionsLive` | Asks to promote a candidate to production, again in place of the request of another person, or to break readers on purpose. | The notices above the versions on Application › Promotions (Releases). |
| `request` | `EhosWeb.ApplicationLive.NextStep` | Asks to promote the newest build's candidate to production. | "Ask to promote it to <environment>" in the card "Newest build" at the top of Application › Promotions (Releases). |
| `request` | `EhosWeb.ApplicationLive.Versions` | Asks to promote a candidate to production. | "Promote <ephemeral environment> to <environment>" in the menu "Actions" of the row of a candidate, on Application › Promotions (Releases). |
| `approve` | `EhosWeb.PromotionsLive` | Approves a promotion. | The page of a promotion, "Your decision" (Promotion). |
| `withdraw` | `EhosWeb.PromotionsLive` | Withdraws a promotion, for the person who asked. | The page of a promotion, "Withdraw request" (Promotion), and Application › Promotions, the row that waits (Releases). |
| `refuse` | `EhosWeb.PromotionsLive` | Refuses a promotion, with the reason. | The page of a promotion, "Refuse" (Promotion). |
| `assistants_all` | `EhosWeb.PromotionsLive` | Shows each change for AI assistants, not the first ones only. | The page of a promotion, "Changes for AI assistants" (Promotion-open). |
| `classify` | `EhosWeb.ResourcesLive` | Says which kind of database a resource serves. | Installation › Resources, the row of the resource (Resources). |
| `validate` | `EhosWeb.TemplatesLive` | Checks the form of a new environment template. | Installation › Templates, "New environment template" (Templates). |
| `create` | `EhosWeb.TemplatesLive` | Creates an environment template. | Installation › Templates, "New environment template" (Templates). |
| `remove` | `EhosWeb.TemplatesLive` | Removes an environment template. | Installation › Templates, the row of the environment template (Templates), and the page of an environment template, its line under the tabs (Template). |
| `general` | `EhosWeb.TemplatesLive` | Changes the general settings of an environment template. | The page of an environment template, the card "Data", "Change" (Template). |
| `make_default` | `EhosWeb.TemplatesLive` | Makes an environment template the default. | Installation › Templates, the row of the environment template (Templates), and the page of an environment template (Template). |
| `bind` | `EhosWeb.TemplatesLive` | Binds a resource to an environment template. | The page of an environment template, the card "Databases" (Template). |
| `unbind` | `EhosWeb.TemplatesLive` | Unbinds that resource. | The page of an environment template, the card "Databases" (Template). |
| `resources_change` | `EhosWeb.TemplatesLive` | Checks the quota and the limits while a person types. | The page of an environment template, "Size of each preview" (Template). |
| `resources` | `EhosWeb.TemplatesLive` | Sets the quota and the limits of each preview. | The page of an environment template, "Size of each preview" (Template). |
| `agree_side` | `EhosWeb.WaitingPromotionsLive` | Agrees to the hosts a utility service reaches, while a promotion waits. | The review of an agreement, from Home › For you (Agreement). |
| `withdraw_side` | `EhosWeb.WaitingPromotionsLive` | Withdraws the agreement to those hosts. | The review of an agreement (Agreement). The page of an environment, the card "Agreements". |
| `agree_entry` | `EhosWeb.WaitingPromotionsLive` | Agrees to a utility service copied into previews. | The review of a copy in previews, from Home › For you (Agreement-preview). |
| `withdraw_entry` | `EhosWeb.WaitingPromotionsLive` | Withdraws that agreement. | The review of a copy in previews (Agreement-preview). Application › Previews. |
| `remove_entry` | `EhosWeb.WaitingPromotionsLive` | Removes the copy from the environment template. | The review of a copy in previews, "Remove from previews" (Agreement-preview). |

## Sections

A section is a part of a page with its own id. The test reads each `<.section>`, `<.table_card>`
and `<section>` of the code, on the page that draws it. A component that takes the id from its
caller counts with each id that a caller gives. The other rows name the main part of a page that
has no section. The states are the
states, notices and empty sentences that the section shows today. The rebuild keeps each of them
(`docs/DESIGN.md`, "The console's layout").

| Section | Page | Place | States |
| --- | --- | --- | --- |
| `navigation` | `/` | The menu on every page: Home, Applications, People and Installation (Main, Phone). Under "More", the pages whose object does not hold them yet. | links that the capabilities of the reader allow, Installation to its first tab that the reader may open, the link of the page open, closed on a phone under "Menu" |
| `account` | `/` | The account box at the bottom of the menu, with its menu and "Sign out" (Notices). | signed in as, Account, sign out |
| `client-error` | `/` | The notices on every page (Notices). | the console cannot reach the server, reconnecting |
| `server-error` | `/` | The notices on every page (Notices). | something went wrong, reconnecting |
| `no-license` | `/` | Home, the first section, "No license is in force", with a button to Installation › License for whoever may open it (Main). | for everyone who opens the console while the chart sets the address of the license server and no license is in force, the button for whoever may open Installation › License, a note for everyone else that an administrator registers the installation |
| `enterprise-warning` | `/` | The banner at the top of every page of the console but Installation › License and the account's pages: the Enterprise license ends, or ended, and what then adds nothing new (Notices). | for everyone from 30 days before the end until 30 days after it, with the error border in the last 7 days and on the day of the lapse; the link to Installation › License for whoever may install a license, a note for everyone else; the button that closes it, except in the last 7 days and on the day of the lapse |
| `enterprise-notice` | `/` | Home, "Enterprise ends on …" or "Enterprise has ended", with a button to Installation › License for whoever may open it (Main). | for everyone who opens the console from 60 days before the Enterprise license ends, with the error border from 14 days before, and after it ended until a new Enterprise license is in force; the button for whoever may open Installation › License, a note for everyone else that an administrator renews Enterprise |
| `for-you` | `/` | Home, the card "For you": the first 5 decisions, then the 5 newest failed deployments and the 5 ephemeral environments that end soonest, each with how many more there are, and "Show all decisions" to the full list (Main, Main-1, Main-0). | promotions that wait, agreements to hosts that wait, a deployment that failed in one of your applications until a later one succeeds there or for 7 days, an ephemeral environment of your applications in the last quarter of its life with the time left and Extend, nothing waits |
| `your-applications` | `/` | Home, the card "Your applications" (Main, Main-1, Main-0). | your roles in each application and where, what runs in production, the open previews and the last deployment, nothing deployed, never deployed, a link to the page of the application when you may open it, no roles, all applications |
| `no-console` | `/` | The page of a person without the console (No-console). | your applications, no applications, account settings, sign out |
| `no-console-applications` | `/` | The page of a person without the console, the card "Applications" (No-console). | the applications, no applications |
| `application-continue` | `/` | The page that continues to an application after sign-in (No-console). | the application, its link |
| `second-factors` | `/account/second-factor` | Account › Second factor, a list with a row for each phone and passkey, a new phone, a new passkey and the recovery codes. | no second factors, as many as EHOS accepts, the mailbox needed before a first second factor, the code from a people manager without mail, the QR code of a new phone, the form of a new passkey with its warning, a browser without passkeys, the recovery codes shown once |
| `theme` | `/account/profile/theme` | Account › Profile, the row "Theme" alone (Account-Profile). | your system, light, dark |
| `confirm-email-change` | `/account/profile/confirm-email/:token` | Account › Profile, a card above the profile that shows a change of email address and confirms it (Account-Profile). | from the old address, from the new address |
| `profile` | `/account/profile` | Account › Profile, a card with a row for the name, the email, the password, GitHub and the theme (Account-Profile). | the email needs mail, a change of email that waits, with the code field while the old address has not confirmed, the errors of each form, GitHub for a person who may open the console, your system, light, dark |
| `terminals` | `/account/sign-ins` | Account › Sign-ins, the card "Terminals" (Account-Sign-ins). | signed in at, how long a sign-in lasts, no terminals |
| `people` | `/people` | People, a table card with search (People). | invited, joined, disabled for a people manager, the mail is off with the link shown once, the column "Roles in" with the places where the reader manages role bindings, for whoever manages them |
| `sign-in` | `/people` | The page of a person, the card "Sign-in" (Person). | invited, with "Send invitation again", joined, with "Give code" and the code shown once, disabled, invited by an application, no mail, your own page without the card |
| `second-factor` | `/people` | The page of a person, the card "Second factor" (Person). | with a second factor, without one, no mail with "Give code" and the code shown once, disabled or invited without the card, your own page without the card |
| `person-github` | `/people` | The page of a person, the card "GitHub", for a people manager, at `?edit=` and at `/bindings/:principal` (Person). | the GitHub accounts linked to the person, how each was proved, no GitHub accounts |
| `reading-requests` | `/people` | The page of an environment, the card "Agreements", the row "Read the people" (Environment). | asks, agreed, agreed and not in use |
| `applications` | `/applications` | Applications, a table card (Applications). | kind (application or utility service), what runs in production, the open previews and the last deployment, nothing deployed, never deployed, no applications, the upload errors, the reasons the manifest is refused |
| `next-step` | `/applications/:name` | Application › Overview and Application › Promotions, the card "Newest build" at the top, for a reader of the tab Promotions: the newest build that is not of a pull request, and its next step on the way to production (Application, Releases). | runs nowhere with "Deploy it", starts, a candidate with "Ask to promote it" (Promotions) or "Promote it", which opens Promotions (Overview), a candidate the reader cannot promote, a promotion that waits with "Review the promotion", approved, none when production runs it |
| `in-production` | `/applications/:name` | Application › Overview, the card "Production environments", for a reader of the tab Promotions (Application). | one row for each production environment: what it runs, the same version as the one above, how long ago and by whom, a promotion that waits, all versions and promotions, no production environment |
| `production-card` | `/applications/:name/promotions` | Application › Promotions, the card "Production environments" above the versions (Releases). | as `in-production` |
| `waiting` | `/applications/:name` | Application › Overview, the card "Waiting for a decision", for a reader of the tab Promotions, when something waits (Application). | each promotion that waits for approval, review it, each candidate with no promotion asked for, ask to promote it |
| `ephemeral` | `/applications/:name` | Application › Overview, the card "Ephemeral environments", one line each (Application). | what runs there, nothing, when it expires, all environments, no ephemeral environments |
| `application-environments` | `/applications/:name/environments` | Application › Environments, a table card: production first, then the ephemeral environments (Application). | the image of the current deployment, nothing deployed, the state, when an ephemeral environment expires, no environments |
| `builds` | `/applications/:name/promotions` | Application › Promotions, the versions (Builds). | the 50 newest and each build that runs as a candidate, a candidate by hand, deploying, candidate, promotion asked for, approved and deploying, in production, the ref filter, no builds, no builds from that ref, removing, the OpenAPI document of a utility service, by email, the details of a version: what GitHub's token named and the short image |
| `roles-in-force` | `/applications/:name/access` | Application › Access, the card "Roles and their versions" (Access-Roles). | the current version in each environment, how it came there, activated by hand, no environments |
| `all-versions` | `/applications/:name/access` | Application › Access, the card "Roles and their versions" (Access-Roles). | latest, current, deployed, how it arrived, what changed, the roles and hosts of a version, no versions |
| `in-force` | `/applications/:name/environments/:environment` | The page of an environment, the card of the current deployment (Environment). | image, manifest, source, state, waits for a database outside the installation, contracts, promotion, addresses, no address, no deployment |
| `before` | `/applications/:name/environments/:environment` | The page of an environment, the card "Before" (Environment). | refused, the failure, replaced by a new secret version, the promotion, no other deployments |
| `sign-in-requests` | `/applications/:name/environments/:environment` | The page of an environment, the card "Agreements", the rows of sign-in (Environment). | asks, agreed, agreed and no longer asked |
| `people-reading` | `/applications/:name/environments/:environment` | The page of an environment, the card "Agreements", the row "Read the people" (Environment). | asks and not agreed, agreed, agreed and not in use, from an environment template |
| `mail-sending` | `/applications/:name/environments/:environment` | The page of an environment, the card "Agreements", the row "Send mail to people" (Environment). | asks and not agreed, agreed with its level, the reply domains |
| `service-callers` | `/applications/:name/environments/:environment` | The page of an environment of a utility service, the card "Callers" (Environment). | asks, agreed, withdrawn, no callers |
| `services-called` | `/applications/:name/environments/:environment` | The page of an environment, the card "Utility services" that it calls (Environment). | the 6 states of the two sides, the address variable, from an environment template, the hosts |
| `data-sessions` | `/applications/:name/environments/:environment` | The page of an environment, the card "Data sessions" (Environment). | opening, open, ended, read, write, every one or your own, a database outside the installation, no data sessions |
| `secrets` | `/applications/:name/secrets` | Application › Secrets, with the environment picked in the card (Secrets). | the name, the version in use, no secrets, read only without the capability |
| `secret-setting` | `/applications/:name/secrets` | Application › Secrets, "Set a secret" in the head of the card (Secrets). | a new secret, a new value |
| `template-defaults` | `/applications/:name/previews` | Application › Previews, the card "Secrets in previews" (Previews, Previews-12). | the values of each environment template, the previews each made, no secrets |
| `default-setting` | `/applications/:name/previews` | Application › Previews, "Set a secret" in the card "Secrets in previews" (Previews). | a new secret, a new value |
| `template-entries` | `/applications/:name/previews` | Application › Previews, the card of each environment template (Previews, Previews-12). | set by, when, removed by someone, the standing people agreement, no environment templates, no roles |
| `service-entries` | `/applications/:name/previews` | Application › Previews, the card "Utility services" of the environment template shown; on a utility service, the card of its copies in other applications' previews, with "Add a service entry" in its head (Previews-12). | the source, the hosts, the side, copies in the previews of other applications, no environment templates, no production |
| `log-lines` | `/applications/:name/logs` | Application › Logs, the card of logs, with "Follow logs" in its head and the filters under it (Logs). | the text filter, the deployment filter, following with each new line at the top, refused, no lines, older |
| `log-lines` | `/installation/logs` | Installation › Logs, the same card of logs (Inst-Logs). | the part of EHOS as the filter, following with each new line at the top, refused, no lines, older |
| `log-lines` | `/installation/logs/security` | Installation › Logs, "Security", the same card of logs (Inst-Logs). | following with each new line at the top, refused, no lines, older |
| `production` | `/applications/:name/promotions` | Application › Promotions, one sentence for each production environment (Releases). | what it runs, nothing runs, a promotion waits, shown only to a person who acts there |
| `promotions` | `/applications/:name/promotions` | Application › Promotions, the latest promotions (Releases). | waiting, approved, refused with the reason, withdrawn, self-approved, four eyes off, no promotions |
| `promotion-review` | `/applications/:name/promotions/:id` | The page of a promotion (Promotion, Promotion-open, Promotion-blocked, Promotion-decided). | each blocking state, try it, the comparison is missing, the same commit, the mail relay, the grants changed, the AI assistants opened earlier, cannot see production, decided |
| `trusts` | `/applications/:name/settings` | Application › Settings, the card "Trusted repositories" (Settings). | GitHub environments, the workflow, protected refs only, the warnings, you cannot see the trusts, no trusts |
| `new-trust` | `/applications/:name/settings` | Application › Settings, "Trust a repository" in the head of the card (Settings). | the warnings for pull requests, tags and branches |
| `graph-deployment` | `/applications/:name/deployments/:id/graph` | The page "Contracts of" a domain, the graph (Domain). | a later deployment is active, several domains, not carried, no contracts |
| `graph-how` | `/applications/:name/deployments/:id/graph` | The page "Contracts of" a domain, one sentence in the card (Domain). | how to read the graph |
| `waiting-promotions` | `/promotions` | Home › For you, the rows of promotions that wait (Main, Main-1, Main-0). | waiting for you, nothing waits |
| `service-sides` | `/promotions` | Home › For you, a row for each agreement to hosts that waits (Agreement). | asks, agreed, withdrawn |
| `entry-sides` | `/promotions` | Home › For you, a row for each copy in previews that waits (Agreement-preview). | asks, agreed, withdrawn, removed |
| `deploy-preview` | `/deploy` | Application › Promotions, "Try in a preview", the comparison line (Builds). | what changes, withdraws a promotion, new application, the roles do not change, a register is needed, the grants changed, people, mail, compute, utility services |
| `deploy-refused` | `/deploy` | Application › Promotions, a build that EHOS refuses (Builds-refused). | the reasons of the refusal |
| `deploy-sign-in` | `/deploy` | Application › Promotions, "Try in a preview", the sign-in clients (Builds). | the clients that sign in, a client added |
| `deploy-refusals` | `/deploy` | Application › Promotions, a build that EHOS refuses, what it needs (Builds-refused). | the needs table, the limit is reached |
| `at-count` | `/deploy` | Application › Promotions, "Try in a preview", when the limit of previews is reached (Builds-refused). | the maximum, the previews that count, removable here or on their own page |
| `environments` | `/installation/environments` | Installation › Environments, a table card (Platform-Environments). | name, type, belongs to, expires, state, cannot read the cluster, removing, no environments |
| `at-count` | `/installation/environments` | Installation › Environments, under the card, when the limit of previews is reached (Platform-Environments). | the maximum, the previews that count |
| `environment-deployments` | `/installation/environments/:name` | The page of a shared environment, the card "Deployed here" (Platform-Environment). | the state of each deployment, no deployments that you can see |
| `environment-delivery` | `/installation/environments/:name` | The card "Events taken here" on the page of a shared environment and of an environment of an application (Platform-Environment, Environment). | waiting, not acknowledged, delivered again, oldest, taking, missed, blocked, at risk, stuck |
| `environment-parked` | `/installation/environments/:name` | The card "Parked messages" on the page of a shared environment and of an environment of an application, shown only when some wait (Platform-Environment, Environment). | the store is full, the count of parked messages you can see, requested with why it waits, lost messages |
| `environment-resources` | `/installation/environments/:name` | The page of a shared environment, the card "Databases" (Platform-Environment). | the default resource, used by a deployment, a database outside the installation, given back, data dropped, no resource bindings of applications |
| `resource-setting` | `/installation/environments/:name` | The page of a shared environment, "Bind" in the head of the card "Databases" (Platform-Environment). | the default resource, a resource of one application, outside the installation |
| `environment-quota` | `/installation/environments/:name` | The page of a shared environment, the card "Quota and limits" (Platform-Environment). | used, quota, ceiling, the quota is clamped, no longer fits, the limits of each container, values that only the API sets |
| `environment-removal` | `/installation/environments/:name` | The page of a shared environment, the card "Remove" (Platform-Environment). | whose deployments go with it, typed confirmation |
| `landscape` | `/landscape` | The map of production, the graph (Landscape). | no environment, choose, loading, empty |
| `landscape-events` | `/landscape` | The map of production, the table "Events" under the graph (Landscape). | the fields, the repeat key, the state of each reader, hidden readers |
| `landscape-beside` | `/landscape` | The map of production, the notes under the graph (Landscape). | not drawn for want of an active deployment, unread graph versions, applications hidden from you with a link to your roles |
| `templates` | `/installation/templates` | Installation › Templates, a table card (Templates). | the seed profile, the default, no environment templates |
| `template-general` | `/installation/templates/:name` | The page of an environment template, the card "Data" (Template). | the seed profile, the default, make default |
| `template-resource-bindings` | `/installation/templates/:name` | The page of an environment template, the card "Databases" (Template). | a resource for each kind, outside the installation, no resources |
| `template-limits` | `/installation/templates/:name` | The page of an environment template, "Size of each preview" (Template). | the quota with the installation column, the limits of each container, values that only the API sets |
| `template-secrets` | `/installation/templates/:name` | The page of an environment template, what applications keep in it (Template). | the applications with values, other applications whose values you cannot see, none |
| `template-entries` | `/installation/templates/:name` | The page of an environment template, what applications keep in it (Template). | the applications with entries, other applications that you cannot see, none |
| `resources` | `/installation/resources` | Installation › Resources, a table card with "Classify" in each row (Resources). | class, kind, where, version, check, serves, gone, cannot be read, no resources |
| `resource-not-listed` | `/installation/resources/:name` | The page of a resource, under its header (Resource). | the chart no longer lists it |
| `resource-outside` | `/installation/resources/:name` | The page of a resource, the card "Outside the installation" (Resource). | the address, the backups, the access |
| `resource-check` | `/installation/resources/:name` | The page of a resource, the card "Check" (Resource). | the state, the message, checked at, the lines, no lines yet |
| `resource-groups` | `/installation/resources/:name` | The page of a resource, the card "Groups of the schemas" (Resource). | the groups, some groups left out, no groups |
| `resource-bindings` | `/installation/resources/:name` | The page of a resource, the card "Resource bindings" (Resource). | the environment, the application, no resource bindings |
| `node-use` | `/installation` | Installation › Overview, the card "Nodes" (Installation). | capacity, used apart from requested, the cluster cannot be read, the reading is old |
| `environment-use` | `/installation` | Installation › Overview, the use of each environment (Installation). | the quota, the use, cannot be read, no environments |
| `application-use` | `/installation` | Installation › Overview, the use of each application in each environment (Installation). | the use, cannot be read, no pods of applications |
| `mail-requests` | `/installation/mail` | Installation › Mail (Inst-Mail). | asks first, no mail agreement, agreed with its level, the reply domains of the request and of the agreement |
| `records` | `/installation/domains` | Installation › Domains, the card "DNS records of the installation" (Inst-Domains). | correct, missing, another value, a CNAME, not checked, the provider as a select in the card, no public certificates, values unknown, the zone is not known yet, who asked the last check, the check failed |
| `problems` | `/installation/domains` | Installation › Domains, "Records to remove", shown only when some exist (Inst-Domains). | the records to remove |
| `addresses` | `/installation/domains` | Installation › Domains, the addresses without a certificate, shown only when some exist (Inst-Domains). | filled, no addresses |
| `map-domain` | `/installation/domains/applications` | "Map a domain" in the head of the card "Domains of applications", and of the card "Domains" on Application › Domains, which offers only the environments of the application (Inst-Domains, Domains). | the allowed parent domains, the entry, named by, mapping blocked, none allowed, values unknown |
| `mappings` | `/installation/domains/applications` | The card "Domains of applications", under Installation › Domains (Inst-Domains), and the card "Domains" on Application › Domains, with the domains of the application only (Domains). | waiting, issuing, switching, active, failed with the reason, lost, removing, no mapped domains |
| `state` | `/domains/:name` | Application › Domains, the row of the domain, opened (Domains). | the state with its sentence, the last check, the advice, the next check |
| `record` | `/domains/:name` | Application › Domains, the DNS record of the domain, opened (Domains). | the record type, the steps for each provider, Cloudflare CAA and DNS only |
| `known-assistants` | `/installation/assistant-clients` | Installation › AI assistant clients, the card of clients, its rows of the known clients (Inst-Assistants). | allowed, not allowed, the host is not named, listed as the other kind |
| `add-assistant-client` | `/installation/assistant-clients` | Installation › AI assistant clients, "List another client" in the head of the card (Inst-Assistants). | the allowed hosts, the warning about a program on the computer |
| `assistant-clients` | `/installation/assistant-clients` | Installation › AI assistant clients, the card of clients, its rows of the clients listed by address (Inst-Assistants). | listed, no AI assistant clients |
| `ei-recipients` | `/installation/empowered-intelligence` | Installation › Empowered Intelligence, the card of the recipients with their keys, and the key file after a key is made. | no recipients; a recipient with its keys and their ends; the warning from 30 days before the last end, after it and with no key; the key file, shown one time to copy or download; the form of a recipient and of a key; without an Enterprise license that names the feature, why it is off and the button that adds a recipient stopped; the role `ei` off, with how to turn it on; the pseudonym key changed, with the button that accepts the new one; a pod with a replaced key, with no button |
| `ei-exports` | `/installation/empowered-intelligence` | Installation › Empowered Intelligence, the card of what each application in production lets out. | no applications in production, no application with the name searched for; exports, paused with the reasons, no export document, a document that lets out nothing; opened, its views that leave and what does not leave, with the reason |
| `license` | `/installation/license` | Installation › License, the identifier of the installation, its state and the license in force. | unregistered, Community, Enterprise, Enterprise ended; Enterprise ends, with the days left, counting the Enterprise licenses that follow; the warning before the end and each lapse; Renewal: renew now, opens on a day, ended and ask again, or, without a license server or a report, install the next license from a file |
| `licenses` | `/installation/license` | Installation › License, the card of the licenses that the installation holds, right after the license in force. | licenses, no licenses |
| `license-server` | `/installation/license` | Installation › License, "License server", under the card of the licenses: its address and the registration. | no license server, Register the installation while no license is in force, registered, a license in force with no registration, registration pending with its code, registration ended |
| `license-advanced` | `/installation/license` | Installation › License, "Advanced", closed, at the end of the page: Check now and Register again, each with what it does, the facts of the report and the last report. | Check now and Register again while a license is in force, full report, only its minimum with the ehosctl commands that change it, the next report, the last report with its result, its content as JSON and the signed report to copy, no report sent |
| `license-enterprise` | `/installation/license` | Installation › License, "Enterprise", a panel after "License server": the state of the Enterprise request as a timeline with the promised times, and "Ask for Enterprise", which opens the license server's page in a new tab. | no request, the next step under a Community license, waiting for a decision, accepted, terms agreed, licensed, closed with a reason, an open request, not registered, a license that allows no report; in force until a day, with the features, and Renew Enterprise from 60 days before the end, or the day the renewal opens; ended, with Ask for Enterprise; a renewal waiting or closed while Enterprise is in force |
| `install-license-form-section` | `/installation/license` | Installation › License, "Install a license" in the head of the card. | a file chosen, refused |
| `second-factor-requirement` | `/installation/second-factor` | Installation › Second factor: whether EHOS requires a second factor of every person and from which day, how many people have none, and the form that sets, moves or turns off the day. | off, a day ahead, in force; without an Enterprise license that names the feature, why it is off and the button that turns it on stopped; an administrator with no second factor of their own |
| `principals` | `/bindings` | Application › Access, a table card with a column "Role" (Access, Access-0). | the role bindings of each person and agent, no one |
| `principal-scopes` | `/bindings/:principal` | The page of a person or an agent, the card "Roles" (Person, Principal). | ends, granted by, from an environment template, the reason, role gone, beyond its owner, ended, extend, bound already, no role bindings, you cannot bind a role to them |
| `bind-form` | `/bindings/:principal` | "Give a role" in the head of the card "Roles" (Person, Access). | included already, the duration and the reason for data roles in production, a database outside the installation |
| `application-roles` | `/bindings/:principal` | "Give a role", what each role of the application grants (Person, Access). | the capabilities of each role |
| `platform-roles` | `/bindings/:principal` | "Give a role", what each role of the platform grants (Person). | the capabilities of each role |
| `my-bindings` | `/account/roles` | Account › Roles, the card "Your roles" (Account-Roles). | the role bindings of you and your agents, no roles |
| `agents` | `/account/roles` | Account › Roles, the card "Your agents", with the form of a new agent under its head (Account-Roles). | no agents, new agent |
| `my-activity` | `/account/activity` | Account › Activity, the card of the audit record narrowed to you (Account-Activity). | about, the details under a row, no decisions, older |
| `mcp-addresses` | `/account/assistants` | Account › AI assistants, the addresses (Account-Assistants). | no MCP server |
| `assistant-steps` | `/account/assistants` | Account › AI assistants, the steps to add an address (Account-Assistants). | the steps for each AI assistant, no assistant listed yet with "Allow" for a client manager |
| `assistant-consent` | `/account/assistants` | Account › AI assistants, what the AI assistant may do (Account-Assistants). | the capabilities that it gets |
| `assistant-sign-ins` | `/account/sign-ins` | Account › Sign-ins, the card "AI assistants", for a person who may open the console (Account-Sign-ins). | signed in at, removed, no AI assistants, ended by a new password without the console |
| `my-data-sessions` | `/account/data-sessions` | Account › Data sessions (Account-Data). | opening, open, ended, read, write, ends with its role binding, no data sessions |
| `link-github-account` | `/account/profile/github` | Account › Profile, "Link a GitHub account" in the row "GitHub" (Account-GitHub). | who is signed in, no GitHub App, an attempt started with ehosctl, linked, refused, the advice to revoke the app on GitHub |
| `github-continue` | `/github-accounts/callback` | The page that continues to GitHub after **Link a GitHub account**, which `EhosWeb.GitHubLinkController` draws (Account-GitHub). | GitHub's authorization page, its link |
| `my-github-accounts` | `/account/profile/github` | Account › Profile, the row "GitHub" (Account-GitHub). | linked, signed in with GitHub or claimed, no GitHub accounts, older |
| `issued-credential` | `/account/credentials` | Account › Credentials, the credential after "Issue" (Account-Credentials). | for, until, the capabilities, the token once, refused when no role grants a capability |
| `check-refused` | `/ehos-yaml` | Check an ehos.yaml, the errors (EhosYaml). | the errors, empty |
| `check-valid` | `/ehos-yaml` | Check an ehos.yaml, the file is correct (EhosYaml). | correct |
| `check-manifest` | `/ehos-yaml` | Check an ehos.yaml, what the manifest adds (EhosYaml). | the roles, what it serves |
| `sign-in-consent` | `/oauth/authorize` | Stays as it is: the consent of a person. | read, read and write, deny, on this computer, the environment |
| `sign-in-refused` | `/oauth/authorize` | Stays as it is: the sign-in is refused. | the refusal, who can grant access, sign in as someone else |
| `sign-in-refused` | `/oauth/end_session` | Stays as it is: the sign-out is refused. | the refusal |
| `sign-in-continue` | `/oauth/authorize/continue` | Stays as it is: the link back to the application. | the link |
| `sign-out-confirm` | `/oauth/end_session` | Stays as it is: the question before sign-out. | sign out, back to the application |
| `signed-out` | `/oauth/end_session/done` | Stays as it is: the person is signed out. | signed out, back to the application |
| `audit-events` | `/installation/audit` | Installation › Audit, a table card with the place and the decision as filters (Audit, Audit-app). | the place and the decision as selects in the head of the card, the details under a row, a release command, EHOS itself, nobody signed in, the whole platform, no decisions, no decisions that match |

## Next steps

- `docs/DESIGN.md`, "The console's layout": the rules that each place follows.
- [D-223](adr/0223-the-console-is-organised-around-its-objects-a-menu-of-4-links-and-one-row-of-tabs-for-each-object.md):
  why the console is organised around its objects.
- `docs/plans/console-around-objects.md`: the steps that move each page to its place.
