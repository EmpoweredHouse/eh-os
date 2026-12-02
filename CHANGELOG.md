# Changelog

All notable changes to EHOS are recorded here, in the
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format. EHOS follows
[Semantic Versioning](https://semver.org/spec/v2.0.0.html); before 1.0.0, any minor version may
break what the one before it offered, and a line that does starts with **Breaking:**. Between
releases the version is the next one's with `-dev`. Each release's section is also its notes on
GitHub (`docs/releases.md`).

## [Unreleased]

### Added

- EHOS takes an application's assistant document, which says which of its commands, queries and
  recorded events an AI assistant may see. The document comes with a deployment, as the part
  `assistant` after the graph documents, and with a build, in an `ehos.bundle/v3` bundle. EHOS
  serves the schema at `/schemas/ehos.bundle/v3.json`, and still reads `v1` and `v2`. EHOS refuses
  a document that opens a capability the manifest does not offer, refers outside itself, features
  more than 5 capabilities, or gives more than 1,000 characters of guidance for one capability. A
  deployment or a promotion that opens a capability that the deployment in force hides needs
  `ehos.application.register`. A deployment without the document opens nothing. No assistant
  reads the document yet (#2041).

## [0.34.0] - 2026-12-02

### Added

- The panel of the graph of a deployment shows the description of a command, a query, an event,
  a contract and a process module. The description shows under the title, where the graph document
  of the application has one. The panel of the landscape shows the description of a contract that
  it draws, and of an event that a publication names. The graph and landscape answers of the API
  carry the `description` of these items (EmpoweredHouse/ehos_contract#724).

- EHOS keeps the seed actor of a domain: the code of the application that loads sample data. The
  panel of the seed actor lists the commands and events that it may not issue. The panel of a
  command says if the seed actor may issue it. The graph answers of the API carry `not_seeded`,
  `seed`, `not_seeded_because` and the value `seed` of `actor_kind`
  (EmpoweredHouse/ehos_contract#724).

- A developer can sign in to EHOS from the MCP Inspector, as the built-in client `mcp-inspector`,
  where the chart's `governance.assistants.mcpInspector` is `true`; `mix ehos.cluster deploy` sets
  it. After the password, EHOS asks the person to allow read access, or read and change access.
  The client gets a token for EHOS's MCP server, which does not run yet, and no credential for an
  application or for EHOS's API. The OAuth scopes are `ehos.mcp.read` and `ehos.mcp.write`.
  EHOS refuses write without read. `governance.assistants.signIn` sets how long an assistant's
  sign-in lasts: at most 7 days, and 1 day unused. A sign-in to `mcp-inspector` lasts at most
  1 day, whatever that setting says (#2031).

- EHOS's image has a bus proxy role, and its release record and `GET /api/v1` list
  `ehos.bus/v1`, the interface that role serves an application's bus adapter.

- Where `events.enabled` is on, the operator runs a bus proxy in the new namespace `ehos-bus` for
  each application that publishes or subscribes in an environment, with a NATS user of its own
  that lasts 30 days, and gives the application's workload its address as `EHOS_BUS_URL`. During a
  rollout the proxy accepts the names and fields of both versions. The operator revokes each user
  it replaces once the proxy's new pod serves and its old pod has stopped; where the account
  already revokes 1000 users, the replaced user works until it expires, and the deployment says
  so. Without events, such a deployment shows `EventsNotInstalled` (#1969).

- On Oracle Cloud, a new server takes a new provisioning key in place: `ehosctl server up
  --provisioning-key` puts it in the instance's metadata, and a timer on the server adds it within
  2 minutes, so the server keeps its disk. The company that owns an installation gets in this way
  when no installation administrator is left. A server made before keeps its key until it is made
  again (#1960).

### Changed

- EHOS reads graph documents with `ehos_contract_graph` 0.13.0, from ehos_contract 0.20.0. EHOS
  reads a graph document when a build or a deployment brings it. If a document has a description
  of more than 500 Unicode code points, EHOS refuses the build or the deployment. When EHOS reads
  them, these documents get a new digest:
  - a document with a description;
  - the document of a domain with a seed actor;
  - a contract document whose commands say if the seed actor may issue them.

  Other documents keep their digest. A document that EHOS kept before this version keeps its
  digest, and shows no description and no seed actor (EmpoweredHouse/ehos_contract#724).

- When an application exchanges a sign-in code with the wrong redirect address, client or PKCE
  verifier, EHOS refuses the exchange and keeps the code for its own client. Before, the code was
  spent, and the sign-in of the person failed. A code that is used a second time ends its sign-in
  only when the client, the redirect address and the verifier match the first exchange. If the
  same client sends the code again while the first exchange runs, EHOS revokes the refresh token
  of that first exchange. EHOS uses attesto 2.32.0 (#2017).

- The startup probes of the governance plane and the data gateway wait 180 seconds, not 60, for
  EHOS to start. Kubernetes restarts such a pod only when it has not started in 180 seconds,
  so an upgrade on a server with 2 CPUs does not restart a pod that starts in up to 3 minutes
  (#1980).

- The data gateway asks for 100m of CPU, not 10m (`gateway.resources.requests.cpu`), so it starts
  faster on a busy server. On 2 CPUs beside a container that kept about 1 CPU of requests busy,
  it started in 26 to 54 seconds, not 95 to 196. The 2 gateway pods reserve 180m more of the
  server's CPU. An upgrade with `--reuse-values` keeps the value the installation had (#1984).

### Fixed

- The console, `ehosctl` and EHOS's API show the mapped domain of an entry in production as its
  address. When the operator removes the canonical address of the entry, they show the mapped
  domain alone. Before, they showed the canonical address, where the browser warned about the
  certificate. If the DNS of the domain no longer leads to the installation, they leave the
  domain out. For up to 1 hour after the upgrade, until EHOS checks the DNS of each mapped
  domain again, they show the canonical address (#2029).
- An installation that turned `events.enabled` on with 0.33.0 can be upgraded: the NATS server's
  volume template no longer carries the chart's version, which Kubernetes does not let an upgrade
  change. Before the first upgrade from 0.33.0, delete that StatefulSet with its pods and volumes
  kept, `kubectl -n ehos-system delete statefulset ehos-nats --cascade=orphan`, and the upgrade
  makes it again (#1976).
- A bus proxy connects to the NATS server whatever the number of events its application publishes
  and takes. The server refused a client whose credential was longer than 4 KiB, which a proxy's
  is with a few durable consumers of long names; it now takes one of up to 128 KiB (#1995).
- A version that publishes and subscribes to more events than its bus proxy's NATS user can hold
  is not applied: its deployment says `EventsTooMany`, with the sizes, and the version in force
  keeps running. One version may hold 22 500 bytes of names, and the versions whose pods run
  together during a rollout 90 000, which fits what NATS takes (#2001).
- While the operator refuses a version with `EventsTooMany`, the bus proxy of the version in force
  keeps working: the operator issues its NATS user again before the user expires after 30 days, and
  revokes the users it replaced. A version refused because the versions of a rollout hold too many
  names no longer changes the data or ends the database sessions of the version in force (#2009).

## [0.33.0] - 2026-11-28

### Added

- EHOS accepts `ehos.manifest/v10`. Its `offers.publishes` lists the events the application sends
  to other applications, with their fields. Its `needs.subscribes` lists the events of other
  applications that it takes in. Both are authority: a version that adds an event, a field or a
  subscription waits for a person who may approve authority changes there. EHOS refuses an event
  published under another application's name, and a utility service that lists either key. A
  version's review in EHOS's API names each event and subscription added, removed or changed. EHOS
  does not deliver events between applications yet.

- The deploy page, a promotion's review and the page that compares two versions list the events a
  version starts or stops publishing or subscribing to, and the fields of each event it adds or
  changes. A deployment's object in the cluster carries its events, each publication with its
  fields and each subscription with the parts of the application that take it.
  `GET /api/v1/environments/:name/events` lists the events in force in an environment, for the
  applications the caller may see there.

- The chart can run a NATS JetStream server in `ehos-system`, for the events between applications
  that EHOS will carry. It is off unless `events.enabled` is `true`. With it on, EHOS's operator
  makes the keys the server trusts on its first start and keeps them in the Secret
  `ehos-nats-keys`. The server takes connections only over TLS, and its network rule admits the
  operator. No event crosses yet (#1931).

- With events on, EHOS's operator gives each environment an account on the NATS server, with limits
  from the chart's `events.streams` and `events.accounts`, and removes it, with what it stored,
  when the environment is removed. An account that does not fit the server's store beside the
  others is made once another environment is removed: an ephemeral environment waits for it, and
  says why; a production environment is ready without it, and says so (#1949).

- With events on, EHOS's operator makes, in each environment, a stream for each application whose
  version in force publishes events, and a durable consumer for each part of an application that
  takes an event it subscribes to. It deletes a consumer when its subscription is dropped, and a
  stream when its application no longer publishes. A stream deletes a message after 7 days by
  default (`events.streams.maxAgeHours`), or earlier when it is full. If the server loses a
  stream, the operator makes it again, and the environment's status and an event name the
  application whose relay a person must reset. The condition `EventsStreams` says what is in
  place. No event crosses yet (#1954).

- A promotion that stops publishing an event is refused when another application's version in force
  in production subscribes to it, also when that application's deployments carry no description of
  their contracts. The refusal names the event and the reader as before (#1924).

- The landscape of an environment lists, for each application you can see, the events it
  publishes there: in force, with their fields, or only declared in the description of a contract.
  For each event it names the applications you can see that read it, granted or only declared, and
  says how many applications that you cannot see are granted it.
  `GET /api/v1/environments/:name/landscape` gives the same as `events`. From 0.56.0,
  `ehosctl landscape` shows it too (#1929).

- A people manager can send the invitation of an application again, from the page of an invited
  person in the console, with `POST /api/v1/people/:id/invitation-resend`, and with
  `ehosctl people resend-invitation`. EHOS mails a new link that opens the same application. The
  roles of the person do not change, and the link before it still works. The command needs
  `ehosctl` 0.51.0 or later.

- An application can keep its data in a PostgreSQL database that the company runs outside the
  installation, such as one on Cloud SQL. List it in `dataResources.external`, or with
  `ehosctl resources add-database`, and bind it in an environment. EHOS checks the database, makes
  each application's schema and roles there, and drops them with an ephemeral environment. EHOS
  does not back up or restore the database: the administrator of the installation arranges its
  backups and restores. The chart no longer needs `dataResources.externalUnderDevelopment`, and
  ignores it. It ran on Cloud SQL, at a public and at a private address. It has not run on
  Amazon RDS yet (#1859). The commands of `ehosctl` for it need `ehosctl` 0.50.0 or later.
  `docs/INSTALLING.md`, "Use a database outside the installation", says how.
- An entry of `dataResources.external` takes `gone: true` when its database is gone for good.
  EHOS then checks nothing there, binds nothing new there, and the teardown of an ephemeral
  environment bound to it drops nothing there. The audit record names what each teardown left
  (`resource.left`), and the console shows the database as Gone. An upgrade that marks a database
  gone while an environment that is not removed is bound to it is refused before it changes
  anything. The cluster tests of EHOS check the mark; nobody has used it, or
  `ehosctl resources mark-gone` and `remove-database`, on a real server yet.
- The answer that opens or reads a data session now names the schema of the application in
  `database.schema`. From 0.51.0, `ehosctl db connect` uses it to set the `search_path` of `psql`
  (#1656).
- The audit record now keeps a tunnel that EHOS refuses for a data session, as
  `data.session.tunnel`. A key that is not the session's is recorded with no actor. A session that
  ended, is not ready, or has 3 tunnels open is recorded as the act of the person of the session.
  EHOS records up to 60 of each kind a minute for each session on each node, and up to 60 of
  another key a minute for each gateway pod on each node.
- The audit record now keeps a read or an end of a data session that names no session. The row of
  a refused read or end now names the session.

### Changed

- **Breaking:** if an application invited a person, an invitation of them from the console or
  the API now asks first. EHOS says that the person can then open the console, and that the link
  from the application stops working. Before, EHOS did both without a word (#1470). The API
  refuses as `confirmation_required` until the request sends `"confirm": true`. From 0.51.0,
  `ehosctl people invite` asks, and takes `--yes`. A script that invites such a person must give
  `--yes`.
- **Breaking:** `GET` and `DELETE /api/v1/sessions/:id` now answer 403, not 404, for an id that
  names no session when the caller may open or manage data sessions nowhere, as for an application
  that does not exist. A caller who may open or manage a session somewhere still gets 404.

- The console draws contracts' graphs with `ehos_contract_graph` 0.11.0, the contract library's
  graph package under its new name (#963). EHOS now keeps each graph document under the format's
  new name, `ehos_contract.graph.v1`, and still takes `eh_os_contract.graph.v1`. So the digest of
  each document an application deployed before changes once: its next deployment stores its graph
  documents again, and the landscape shows them as before.

- **Breaking:** The chart refuses `gateway.replicas` times `gateway.maxTunnels` above 100,000,
  because each data relay pod can hold every tunnel of the gateway. Lower one of the two values
  before you upgrade.

- **Breaking:** Access to the data of a production environment now ends on its own. A role
  binding of `ehos.data_reader` or `ehos.data_writer` in a production environment has an end and
  a reason. Other role bindings are as before.
  - Give a reason when you bind the role. EHOS refuses such a role binding without a reason. It
    refuses a reason or a time on any other role binding.
  - Give how long the role binding lasts, from 1 hour to 7 days. If you give no time, it lasts 24
    hours. The chart sets these two times in `dataAccess.productionBinding.defaultDuration` and
    `dataAccess.productionBinding.maxDuration`. The maximum can be up to 90 days.
  - To extend or shorten the role binding, bind the same role to the same person there again. In
    the console, select **Extend role binding** in its row.
  - After its end, the role binding grants nothing. EHOS removes it within a minute, and the audit
    record shows `role_binding.expire`.

  The role bindings page, `POST /api/v1/role-bindings` and `ehosctl role-bindings bind --for
  --reason` ask for the time and the reason. The role bindings page, `GET /api/v1/role-bindings`
  and `ehosctl role-bindings list` show the end and the reason. **My roles**,
  `GET /api/v1/me/roles` and `ehosctl roles` show the end, in `expires_at`. `ehosctl` does this
  from 0.52.0.
- **Breaking:** In a production environment, only a role binding of `ehos.data_reader` or
  `ehos.data_writer` there opens the data of an application. `ehos.administrator` and
  `ehos.application_administrator` bound in a production environment stop opening its data at the
  upgrade, and keep their other capabilities. EHOS ends a data session opened through them within
  about 10 seconds, and closes its connections within about half a minute. To reach the data, bind
  one of the two data roles with a reason.

  At the upgrade, EHOS gives each role binding of the two data roles in production the default end,
  `dataAccess.productionBinding.defaultDuration`, counted from the upgrade. The audit record shows
  each one as `role_binding.expire_set`. To keep the access, bind the role again before that end. A
  role binding of the two data roles in production that has no end opens no data. During a rolling
  upgrade, a pod of the older version can still make one. The next start of the governance plane
  gives it the default end. To use it before then, bind the role again.
- A data session in a production environment ends 10 seconds before the end of the role binding that
  it is held through, if that comes before the end that the session asked for. EHOS refuses a
  session with `binding_ends` when that role binding ends in less than a minute. If a person
  shortens the role binding, EHOS moves the end of the open session earlier. Once the database has
  the new end, EHOS ends the connections of the session at that end, also when the governance plane
  is stopped. The session's JSON says in `ends_with_role_binding` whether the role binding sets its
  end. The data sessions pages of the console, `ehosctl db connect` and `ehosctl db tunnel` say so,
  `ehosctl` from 0.52.0.

### Fixed

- The data gateway now accepts a frame that carries exactly 1 MiB. Before, it closed the tunnel
  with code 1009, because it counted the header of the frame in the limit.

### Security

- On its first boot, a new server now turns off password authentication in SSH, and closes a
  session that signs in as root with the operator's key. Before, these settings came only from the
  Ubuntu image of the cloud provider, which turns both off. A server that exists keeps them as its
  image set them, and needs no change.
- The log-in page of the console refuses a password after 10 wrong passwords for one email
  address in 15 minutes, and after 30 wrong passwords from one network address when EHOS ends the
  console's TLS itself. Each pod of the governance plane counts apart. The refusal tells the
  person when to try again. EHOS does not check the password that it refuses, also when it is
  correct. Anyone can use up the attempts for an email address. If EHOS sends mail, the person can
  then sign in with a sign-in link. If not, the person waits until the 15 minutes end.
  `ehosctl login` signs in on the same page, so the same limit applies to it. The audit record
  shows one refusal for each period of 15 minutes, not one for each attempt. Wrong passwords are
  recorded within the bound that applies to the other refusals of the log-in page: past 60 a
  minute, EHOS counts them in its logs only.
- A data session's role now signs in to its instance only from the pods of the data relay. The
  data relay is a new part of EHOS beside the instances. It carries the connections of the data
  gateway. An instance refuses the role from a pod of an application that uses the same instance.
  A pod that gets the address of a stopped relay pod passes until CloudNativePG updates the rules
  of the instance, and it still needs the password of the session. During the upgrade to this
  version, a new data session can fail for about a minute, until the instances admit the relay.
- The chart now always makes the namespace `ehos-data`, with its rule that denies all traffic and
  the operator's rights there, also when it lists no database instance. Before, when an upgrade
  took the last instance out of the list, the operator could not end the database role of a data
  session on that instance before the role expired.
- A data session's database role now ends when its session's end moves earlier, also when the
  new end is still ahead. Before, the role kept its first end until the operator saw the new end
  pass, so with the operator stopped it signed in until the first end.
- The operator now ends a data session whose password verifier in the cluster was replaced before
  CloudNativePG first applied its role. Before, it saw only a replacement after that.
- A person who may open or manage data sessions in no place now sees one refused row in their own
  activity, whatever the session id or application name that they sent. Before, the row named
  another capability when the session or the application existed, so the person could find out
  that it existed. A person still reads and ends their own sessions.
- EHOS opens no data session on a database instance that the chart no longer lists, and refuses
  it with `not_listed`. Such an instance keeps the rules for sign-in that its last listing wrote,
  and these can admit a session's role from any application pod. EHOS also ends a data session
  that is open on such an instance, within about 10 seconds of the upgrade that takes the instance
  out of the list. The audit log records each end, and the refusals up to the bound it keeps for
  a person's refusals at a data session. The keeper ends a connection that is open on such an
  instance after the end of its session, as on a listed instance, while the Cluster of the
  instance is kept. Each `helm upgrade` finds these instances. If you render the chart without the
  cluster, as `helm template` or Argo CD does, the keeper reaches only the listed instances.
- An admission policy accepts the `DatabaseRole` of an application's owner or runtime role from
  the operator only in the object named for that role. Before, a stolen operator account could make
  a second object for a kept role, labelled for removal, and delete it to ask CloudNativePG to drop
  the role.
- EHOS takes db_connection 2.10.3, which corrects EEF-CVE-2026-133555. An attacker who can make
  an application decode an untrusted Erlang term can forge a database stream that calls a function
  when it is read. EHOS decodes no untrusted Erlang term, so the advisory did not reach it.

## [0.31.0] - 2026-11-22

### Added

- An environment template holds service entries. An entry names an application, a utility
  service, and the production environment that the application's previews copy the service from.
  - A person who may deploy the service sets an entry.
  - A person who may deploy the service, or one who may approve the application's releases,
    removes it.
  - A service can send data to hosts outside the installation. A person who may approve the
    application's releases then agrees to those hosts, or withdraws that agreement. The agreement
    covers every build deployed to the application's previews, builds that no person reviewed
    included.
  - EHOS's API lists, sets and removes the entries, and agrees to and withdraws their hosts. The
    first release of `ehosctl` after 0.44.0 does the same with `ehosctl env template service-entry`.
  - EHOS refuses to remove a template that holds an entry.
- A deployment to an ephemeral environment can now copy utility services into it. It copies each
  service that the template names for the application and that the version asks for. The
  environment's template entries must be on.
  - The copy is the build that is active in the entry's production environment. A build that is
    still rolling out there is not copied. The application may call the copy.
  - EHOS refuses the deployment when a copy cannot be made there, and names the service. For
    example, a secret of the service has no value there, or the copy's name is taken or too long.
    A deployment that does not fit the quota names the services it copies.
  - EHOS skips an entry when the copy cannot be given. For example, the service needs a database,
    the source has no active build, the hosts are not agreed, or the person who set or agreed it
    lost that right. The deployment's record names each entry skipped and why.
  - A removed entry, a withdrawn agreement or a lost right reaches a preview at the application's
    next deployment there. Until then, the copy stays. Before it counts the quota, that deployment
    withdraws a copy whose entry is gone or skipped, or that the version no longer asks for.
- The console shows the service entries of environment templates.
  - A utility service's page lists the entries that name it. A person who may deploy the service
    adds and removes them there.
  - On the Approvals page, a person who may approve an application's releases agrees to an
    entry's hosts, withdraws that agreement, and removes the entry.
  - An application's page lists its entries, and its preview marks a utility service that a
    template copied there. EHOS's API gives that template as `from_template` on the service
    agreement.

### Fixed

- A tunnel of a database session that ends now closes with the end reason, also when the instance
  ends the connection first. Before, `ehosctl` was often told "instance closed", and not that the
  session ended or that the person lost the right to it.

### Security

- EHOS takes Phoenix 1.8.17, which corrects EEF-CVE-2026-128361 and EEF-CVE-2026-129344, and
  Phoenix PubSub 2.4.1, which it needs. EHOS uses no Phoenix Presence and declares no channel. Its
  only broadcasts to browsers are `disconnect` messages with an empty payload, so neither advisory
  reached it.
- EHOS takes Phoenix LiveView 1.1.34, which corrects EEF-CVE-2026-126334. With an earlier
  version, a browser could open a console page again and skip the checks of its group of pages.
  Each console page also checks the person who is signed in, so no page opened that way.
- EHOS now refuses `forbidden` to an agent that may not set or remove a role entry or a people
  agreement on an environment template. Before, EHOS refused it `not_a_person`
  only for an application that exists, which told whether an application of that name existed.
  An agent that holds the capability is still refused `not_a_person`.

## [0.30.0] - 2026-11-19

### Added

- The data gateway carries a person's data session to its database, at `data.<host>`: one
  WebSocket for each database connection, with TLS between the client and the database inside it.
  The gateway accepts a connection only from the client that holds the key of the session. It
  checks each session every 15 seconds and closes its connections when the session ends or its
  person loses the role binding. While the governance plane does not answer, the gateway refuses
  new connections and keeps the open ones until their session expires. A session expires at
  most 8 hours after it opened. The gateway's certificate comes from a CA of the installation.
  The chart adds no DNS record: without a record for `*.<host>`, add one for `data.<host>`. The
  gateway runs only where the chart makes data instances and the governance plane's ingress is on
  and ends its own TLS (`governance.ingress.tls.secretName`). Set `gateway.enabled: false` to run
  no gateway.
- A data session's answer says how to reach it: `tunnel` (the gateway's URL and the WebSocket
  subprotocol), `database` (the host, port, database and user), `dataCa` and `gatewayCa`.
  `GET /api/v1/data-ca` answers the two CAs, which `ehosctl` keeps from its first login.
  From `ehosctl` 0.42.0, `ehosctl db tunnel` reaches a data session for any PostgreSQL client.
  `ehosctl db connect` cannot start `psql` yet (EmpoweredHouse/ehos-tools#976).
- The console shows open data sessions. The tab of an environment on the page of an application
  lists the sessions there: every session for a person who manages role bindings there, and
  their own for anyone else who may open one. The new page **My data sessions** (`/me/sessions`)
  lists the open sessions of the person who is signed in. **End data session** on each row ends
  the session, as `DELETE /api/v1/sessions/:id` does.
- `GET /api/v1/promotions/:id` gives `kind`, which is `application` or `service`. For a
  promotion of a utility service that waits for a decision, it also gives `service_callers`: the
  callers of the service in that environment, with their service agreements. For a person who
  does not deploy, register or approve there, `service_callers` is null.

### Changed

- EHOS refuses a deployment of a utility service that serves nothing while applications have a
  service agreement for it in that environment. The refusal names those applications. Withdraw
  their service agreements first. Before, the deployment went through, and each of them lost the
  service's address without a record.
- `GET /api/v1/resources` gives each resource its `host`, `port` and `database`, whether the chart
  still lists it (`listed`), and for a database outside the installation the state of its last
  check and when it ran. `GET /api/v1/resources/:name` shows one resource, the lines of its last
  check, and the bindings that name it.
- **Breaking:** EHOS refuses to bind a resource that the chart no longer lists, with `not_listed`,
  and a first deployment gets no schema on one: it is refused as `unbound`. An upgrade marks such
  a resource, and an upgrade that lists it again takes the mark away.
- Each upgrade runs a Job first, with the new image, which signs in to EHOS's database as its
  owner and refuses an upgrade that takes away or moves a database outside the installation that a
  resource binding names. Helm deletes the Job once it succeeds and keeps one that refused, with
  its log (`kubectl -n ehos-system logs job/<release>-upgrade-check`). When EHOS's database does
  not answer within 90 seconds, the Job checks nothing and the upgrade goes on. The operator may
  now delete an `EhosResource`, which it does an hour after the chart stops listing it.

- The console's review of a promotion of a utility service says that the approver confirms that
  the service does what the applications that call it need. It no longer speaks of
  specifications or subscriptions, and shows no rows for capabilities or roles. While the
  promotion waits, it lists the applications that ask to call the service in that environment,
  with their service agreements. When the promotion adds a host outside the installation, it
  names the applications that the approval agrees for.
- **Breaking:** `POST /api/v1/applications/:name/environments/:environment/sessions` accepts as
  `publicKey` only an ECDSA P-256 public key, its `SubjectPublicKeyInfo` in base64. No released
  client sent another.
- A data session ends with the reason `revoked` when its person no longer holds the role binding
  for it, or is disabled. EHOS finds this when the data gateway checks the session's open
  connections, or when a client opens a connection. Until then, the session and its database role
  stay, and the gateway refuses a new connection for it.
- The chart installs the CRD `EhosResource`, also where no database outside the installation is
  used. The operator may list nodes and `networking.k8s.io/servicecidrs` in the cluster. It may
  read `ehosresources` in its namespace, write their status and delete one. The governance plane may read
  `ehosresources` in its namespace. Where the data gateway runs, the governance plane may also
  create `tokenreviews`. Where `dataResources.external` lists a database, the operator may create
  and delete Jobs and Secrets in `ehos-data` and read its pods' logs. If `crds.enabled` is
  `false`, apply the CRDs in the chart's `files/crds/` before the upgrade.
- EHOS deploys an application that asks for a utility service to a production environment only
  once the service's deployment there is active. While the service rolls out, the deployment and a
  promotion's request and approval are refused, and the reason says to ask again once it is
  active. Before, the application got the service's address at once, and lost it if that rollout
  failed.
- The address of an entry inside the installation, which a caller of a utility service gets in
  `EHOS_SERVICE_<NAME>_URL`, uses port 8080, whatever port the entry is served on. When a utility
  service moves an entry to another port, its callers keep their address and are not started
  again. The entry's own port still answers, for an address given before. When the operator is
  upgraded, each caller of an entry not on port 8080 starts again once; if the operator is rolled
  back, such a caller reaches the service only once it has started again.

### Fixed

- While an upgrade of EHOS rolls out, a server of the earlier version that still answers makes no
  decision once the new version has changed the database: no deployment, build, promotion,
  registration, other change or credential. A sign-in to the console is the one exception. Its
  background work that deploys and expires also stops. EHOS's API answers 503 with the code
  `upgrade_in_progress`, and the console shows the same sentence on the page. Before, that server
  decided by the rules of the earlier version. Only servers of 0.30.0 or later have this check.
  During an upgrade from 0.29.0, the servers of 0.29.0 still decide.
- While a rollout is stalled, a mapped domain now reaches the cluster for an entry that the
  running version serves in public. While the rollout of a utility service is stalled, a service
  agreement given or withdrawn now reaches the rule that admits its callers. The `EhosDeployment`
  status has the new field `stalledDeployment`.
- When EHOS changes the mapped domains or service agreements of a deployment that was available,
  and the rollout that follows does not progress, the operator no longer puts back the deployment
  as it was with the earlier domains or service agreements. Before, it kept that copy until the
  next deployment, so the change did not reach the pods. The `EhosDeployment` reports such a
  rollout as not progressing.
- While a deployment moves an entry to another port, the network rules admit the ingress
  controller and the callers of a utility service to the old pods and the new ones. The rules now
  name the entry, not its port. Before, they admitted only the new port, so the old pods were cut
  off until the new pods were ready. The callers of a utility service still get a new address
  with the new port, and are started again with it.
- When EHOS refuses to list service agreements, the message now also names `ehos.release.approve`,
  which admits the listing for an application that is not a utility service.
- A service agreement for a caller that is no application, or that is a utility service, is now
  refused with 409 `not_requested`, as for an application that does not ask to call the service.
  Before, EHOS answered 404 `not_found`, so a person who may deploy the utility service could
  learn which application names exist.
- A deployment whose workload was available once moves to active, though a later rollout of it,
  for a new service agreement, a switched mapped domain or a restart, has not finished. Before, it
  stayed activating until such a rollout finished, and the deployment it replaced stayed in force.

### Security

- EHOS ends a person's database session at the next pass of its watch, every 10 seconds, once the
  person no longer may hold it: a role binding removed, a grant revoked, an entry of an
  environment template removed, or the person disabled. The session's role then loses its rights
  as for any session that ends. Before, EHOS ended such a session only when a tunnel through the
  data gateway was open, so the role could sign in from elsewhere until the session expired.
- While an upgrade of EHOS rolls out, a console page that a server of the earlier version refuses
  is logged as one line. Before, the report of the page's stop held the form's fields and the
  page's state, such as the email address of a person being invited.
- Plug 1.20.4, from 1.20.3, for EEF-CVE-2026-120287: the multipart parser counted a part with no
  headers as 0 bytes towards its length limit. A request with many such parts could make a node
  read and parse much more than the limit. EHOS parses multipart bodies on its public endpoint
  before it checks who sends them.
- A withdrawn service agreement admits no new connection from the application to the utility
  service, also when the service's rollout is stalled. Before, the application could connect
  until a new deployment of the service. A connection that is open at the withdrawal can stay
  open. For a rollout that stalled before the upgrade, this holds after the operator and the
  governance plane have each passed on it, which takes seconds.
- EHOS uses idna 8.0.0, which fixes EEF-CVE-2026-117678, and public_sufx 0.8.20261106. Before, a
  long label in a domain that a person maps to an application cost the server about a fifth of a
  second of CPU for each request. EHOS now refuses a domain to map that has a label of digits, or
  one that starts with a digit, beside a Hebrew or Arabic label. A domain mapped before stays
  mapped, and is still found and removed by the name it is kept as.
- In a person's own activity, in the console and through EHOS's API, a refused row shows its
  application only when the person may open that application, and its environment only when they
  may open the application there. A refused service agreement, people agreement, mail agreement or
  role binding by name records the same details whether the application is one or not. Before,
  such a row told whether an application or an environment of the name the person asked for
  existed. The application's administrators still see each refusal in the audit record. A refused
  agreement recorded before this version still holds the application's id in its details.

## [0.29.0] - 2026-11-16

### Added

- A deployment, and a rotation of a secret, ends the database sessions on its application in its
  environment before its workload changes, and EHOS records each end. The operator applies the
  new workload once the roles of those sessions have lost their sign-in and are being dropped, and
  the keeper has had 15 seconds to end their connections. A session asked for while the new
  workload rolls out is refused.
- EHOS's API opens, lists and ends a person's data session on an application's database:
  `POST` and `GET /api/v1/applications/:name/environments/:environment/sessions`,
  `GET /api/v1/sessions`, `GET` and `DELETE /api/v1/sessions/:id`. The request carries the
  SCRAM-SHA-256 verifier of a password that the person's client made, never the password. EHOS
  answers when the database accepts the session. EHOS records each opening, refusal and end. A
  person opens at most 10 sessions in an hour and one at a time on an application in an
  environment. No tunnel reaches a session yet, and `ehosctl` has no command for it yet.
- Two platform roles: `ehos.data_reader` opens sessions that read an application's data, and
  `ehos.data_writer`, bound only in one environment of one application, opens sessions that also
  write its rows. `ehos.application_administrator` now reads data too. In a production
  environment, a session needs a role binding in that environment.
- Each instance in `dataResources.postgres` limits data sessions to its `sessionConnections`,
  each session counted at 3 connections. With the default of 10, an instance takes 3 sessions.
- `ehos.yaml/v8` adds two keys. `kind` says what the workload is: `application`, or `service` for
  a utility service, which has no contract. A file without `kind` is the file of an application.
  `needs.services` lists the utility services that an application calls, by name. The schema and
  EHOS refuse the file of a utility service that has no `application`, or that gives
  `needs.database`, `needs.people`, `needs.mail`, `needs.services`, `sign_in` or a public entry of
  `serves`. The check page and `POST /api/v1/ehos-yaml/check` show the kind and the services.
- `ehos.manifest/v9` carries `ehos.yaml/v8`. A manifest that says `kind: service` registers a
  utility service: it offers no capability and no role, and names no contract. EHOS refuses a
  manifest with no capability or no role that does not say `kind: service`, as before. Register a
  utility service with `POST /api/v1/applications/manifests`, or upload its `ehos.yaml` at
  **Applications** in the console, which writes the manifest from the file.
- EHOS records the kind of each application when its first manifest registers it, and refuses a
  manifest of the other kind under that name. Every application registered before has the kind
  `application`. The applications list, the page of an application,
  `GET /api/v1/applications/:name/versions` and the check of a manifest show the kind.
- The review of a deployment, in the console and in `POST /api/v1/deployments/preview`, shows the
  utility services that the deployment asks to call, and the kind of the workload.
- EHOS deploys a utility service to an ephemeral environment of its own and promotes it to a
  production environment, as it does an application. The same people approve the promotion.
- A utility service can name hosts outside the installation in `needs.egress`. It reaches them, and
  no other host outside, through a proxy of its own, as an application does. The hosts are part of
  its authority: a change of them needs `ehos.application.register`.
- The pods of a utility service carry the label `ehos.empowered.house/kind: service`. Only the
  operator, and the controllers that make its pods, can set or remove that label. These pods open
  no connection to the other pods of their environment. They still reach DNS, the log collector
  and the ingress controller.
- A service agreement lets one application call one utility service in one environment. A person
  who can deploy the utility service there gives and withdraws it, on the environment tab of the
  service or with `POST` and `DELETE` on
  `/api/v1/applications/:service/environments/:environment/callers/:application`. EHOS records
  each one. The tab of the service, the tab of the application and
  `GET /api/v1/applications/:name/environments/:environment/services` show them. While a service
  agreement holds, and the deployment of the application still asks for the service, the
  operator lets the pods of the application, and no other pod, open a connection to the ports of
  the service. EHOS then gives the application the address of the service in
  `EHOS_SERVICE_<NAME>_URL`, and starts its pods again for it. A change takes effect without a new
  deployment of either side. No other pod of the environment reaches a utility service.
- Where the version in force of a utility service in an environment names a host outside, a service
  agreement there holds only after the side of the application also agrees. A person who can
  approve the releases of the application there agrees or withdraws on the environment tab of the
  application, on **Approvals**, or with `POST` and `DELETE` on
  `/api/v1/applications/:application/environments/:environment/services/:service`. EHOS records
  each one. The side of the application agrees to the hosts that it is shown, and EHOS refuses the
  agreement if they are no longer the hosts in force. If the hosts change other than by a
  promotion, the service agreement stops holding until the side agrees again.
  A service agreement that is withdrawn and given again needs the side of the application again.
  One person who holds both rights can agree for both sides.
- The hosts of a utility service show on its tab, on the tab of each application that asks for it,
  on **Approvals**, in `GET …/environments/:environment/services`, and in
  `GET …/environments/:environment/deployments` as `services_hosts`. The review of a deployment or a
  promotion of an application that starts to ask for a utility service shows the hosts of the
  service in that environment.
- A promotion of a utility service that adds a host, or a port of a host, also decides for each
  application with a service agreement there. The request lists the hosts and these applications.
  The approver needs `ehos.release.approve` there for each application, or the approval is refused
  as `callers_not_held`. An application that gets a service agreement after the request refuses
  the approval as `callers_changed`; ask for the promotion again. An approval agrees for the side of
  each application, so no application loses the service.
- EHOS refuses to deploy or promote an application to a production environment when a utility
  service that it asks for has no deployment there. In an ephemeral environment of the
  application, EHOS deploys it and gives it no address of a service.
- `ehos.bundle/v2` lets the bundle of a utility service hold one OpenAPI file of at most 1 MiB.
  EHOS keeps it with the build as it came. A person who may read the builds of the service
  downloads it from the **Builds** tab, or with
  `GET /api/v1/applications/:name/builds/:id/openapi`. `POST /api/v1/applications/:name/builds`
  takes it as the part `openapi`, after the graph documents. EHOS refuses an OpenAPI file in the
  build of an application. `ehos.bundle/v1` is unchanged.
- The chart installs a fourth kind of object, `EhosSession`: a person's database session on one
  application. From it, the operator makes a database role on the instance of the application. The
  role is a member of the read group or the write group of the schema, and signs in until the end
  of the session. At the end, the operator takes the sign-in and the group from the role, then
  drops it. The operator also does this when the object is deleted, or when the deployment is
  removed. The governance plane writes an `EhosSession` when a person opens a session through
  EHOS's API.
- The chart has a new value, `dataAccess.maxSessionTtl`: the longest time that a person's database
  session can last, from 1h to 8h (8h unless you set less). The chart refuses another value.
- Each application's schema has two more database roles, `<schema>_read` and `<schema>_write`.
  They cannot sign in and have no password. The first can read the tables of the schema; the
  second can also insert, update and delete rows. A later database session will use one of them.
  After the upgrade, the operator makes them for each application and runs the grants job of each
  application one time again.
- The chart runs a new part of EHOS, the keeper, in the namespace `ehos-data`. At the end of a
  person's database session, the keeper ends the connections of that session on each pod of the
  instance, also on a standby, and also when the governance plane and the operator are stopped.
  The keeper has no access to the cluster's API and opens no port. Each instance gets a database
  role `ehos_keeper`, which signs in with a certificate from the keeper's pods only, and a Service
  `ehos-pods-<instance>` that gives the keeper the address of each pod. The chart changes the
  `pg_hba` of each instance for this; PostgreSQL reloads it without a restart. The keeper uses 3
  of the connections that each instance reserves.

### Changed

- A deployment or a promotion that EHOS refuses `no_room` now says how to make room: whom to ask
  to raise the quota or the limits of the environment, or the ceiling of the installation, or that
  the application can change `needs.compute`. For an ephemeral environment made from an environment
  template, it can say to make a new one from a template with more room.

### Fixed

- If a database instance is deleted and made again with the same name, the operator now gives its
  applications' roles their rights on their schemas again. Before, the applications could not use
  their tables on the new instance.
- If the Kubernetes API answers slowly, the operator no longer stops its periodic checks in the
  middle and starts them again at once. A slow check goes on in its own task, and the operator
  runs at most 20 such checks at the same time.
- If a person or a pipeline removes an ephemeral environment while the operator still makes it,
  the operator now deletes the namespace of the environment. Before, the namespace stayed in the
  cluster with nothing in it. A new environment does not take over a namespace that an earlier
  environment of the same name left.
- The operator deletes such a namespace on its own only for an ephemeral environment. If the
  namespace belongs to a production environment, for example after a cluster restore, the operator
  leaves it, and logs a warning with its name and type every 30 seconds. It also leaves a namespace
  that an earlier version made, because it does not say its type. Find these namespaces in the
  operator's log. Delete one whose type is "not known" with `kubectl delete namespace` only after
  you make sure its environment is gone. Delete one whose type is production only if its
  environment is gone for good. If its `EhosEnvironment` was made again, for example by a restore,
  read the object's new uid with `kubectl -n ehos-system get ehosenvironment <name> -o
  jsonpath='{.metadata.uid}'`. Give it to the namespace with `kubectl label namespace <namespace>
  ehos.empowered.house/environment-uid=<uid> --overwrite`. The operator then takes the namespace
  over while its applications keep running.
- If the database fails to give an ephemeral environment its template's role bindings, the
  deployment there still succeeds. The same holds for the people agreement. Before, the person or
  pipeline got an error, and a pipeline that tried again made a second deployment. EHOS gives the
  missed role bindings about 30 seconds later. The people agreement comes with the next deployment
  by a person (#1338).
- A request to map a domain that names an application or an environment that EHOS does not know
  says which one, with its name, and the `ehosctl` command that lists the names. The code of the
  refusal stays `not_found`.

### Security

- The operator removes the database role `ehos_sessions`, which EHOS 0.24.0 to 0.28.0 made on each
  data instance with an application's database. The role could read and change the data of every
  application on its instance. On every instance, the operator first takes from the role its
  sign-in, its right to make roles and to end connections, and its password. Each deployment's
  grants then take back what the role holds, and CloudNativePG drops the role. An instance that
  keeps the schema of a removed deployment needs one statement from the installation
  administrator, who also deletes each Secret `ehos-sessions-<instance>`: see "Remove the role
  `ehos_sessions` that EHOS 0.24.0 to 0.28.0 left" in `docs/INSTALLING.md`. The section of 0.23.0
  below lists the role, its Secret and the kept connections, but the first release with them is
  0.24.0.
- **Breaking:** the server modules refuse an SSH block wider than `/16`, 65,536 addresses, in
  `ssh_from`. Before, they refused only `0.0.0.0/0`, so a block such as `128.0.0.0/1` admitted
  SSH from half of the internet. `ehosctl server up --ssh-from` refuses the same widths. If a
  server admits SSH from a wider block, run `ehosctl server up` with a narrower one, or with none,
  before `server tunnel`, `server status` or `server down`: OpenTofu refuses the recorded block
  until then.
- The network rule of EHOS's own database admits, out of its instances, only DNS, the API server
  and each other. Before, it held only what reached them, so code that ran in an instance could
  send the audit record, the people and their role bindings to any host outside. A chart rendered
  without the cluster admits the API server's port on any address, as for the other components.
- If a person may not read or change the secrets of an application, EHOS records at most 60 such
  refusals a minute for each person and action. The same bound applies to the role entries and the
  people agreement of an environment template. Before, each refusal was a row, so a person who
  repeated a call that they may not make filled the audit record without a bound. Past the bound,
  EHOS refuses the call all the same, and its own logs count the refusal (#1304).
- A person who may change the secrets of an application, or the role entries or the people
  agreement of an environment template, can still get a refusal. Examples are a secret name that
  is not valid, a role that is not the application's, or an entry that is not there. EHOS now
  records at most 60 such refusals a minute for each person and action. Before, each was a row.
  These refusals have their own bound, so they do not hide a refusal of what the person may not
  do (#1516).
- The chart refuses an `environments.dns.ports` that is empty. Before, every rule to the
  cluster's DNS then admitted every port of the DNS pods: each component's, each environment's and
  each egress proxy's.
- EHOS signs people in with version 2.19.0 of attesto, its OpenID Connect library, in place of
  2.1.0. The author of attesto withdrew 2.1.0 for a security fix in SD-JWT key binding, a part
  that EHOS does not use. The token endpoint now also refuses a client assertion whose `typ` is
  not `JWT` or `client-authentication+jwt`. It also refuses one that carries a parameter of an
  authorization request, such as `redirect_uri`. It refuses an assertion larger than 16 KiB, one
  whose `nbf` is more than 60 seconds in the future, and one whose `exp` is before its `iat`. An
  application that signs in through `eh_os_contract_auth` sends none of these.

## [0.28.0] - 2026-11-10

### Added

- A role binding and a people agreement that an ephemeral environment got from its environment
  template name the environment template: on the page of the person's role bindings, on the
  person's own roles, on the People page and on the tab of the environment. A role binding from an
  environment template says that it gives no right to grant roles through the application. A
  people agreement from an environment template says that the application cannot read the people
  through it while a deployment by a pipeline is in force, or one failed after the active
  deployment. `GET /api/v1/role-bindings` and `GET /api/v1/people-agreements` give the name as
  `from_template`, and `GET /api/v1/me/roles` gives it with who set the role entry.
- The page of an application has a tab **Environment templates**, which the tab **Ephemeral
  secrets** was. It shows, for each environment template, the secrets for ephemeral environments,
  the role entries and the standing people agreement of the application, each to whoever may set
  it. A person who manages the role bindings of the application adds and removes role entries
  there. A people manager gives and withdraws the standing people agreement there. The page of an
  environment template lists the applications that have role entries or a standing people
  agreement on it.
- The forms that make an ephemeral environment, on the Environments page and on the Deploy page,
  have a box that gives the role bindings and the people agreement of the environment template.
  The box is set at first. If a person clears it, the environment never gets them.
- An administrator maps a domain of the company, such as `ledger.client.example`, to a public entry
  of an application in a production environment, on the console's new **Domains** page, with
  `ehosctl domains map` (ehosctl 0.38.0 or later), or with `GET`, `POST` and `DELETE` on
  `/api/v1/domains`. EHOS refuses a domain outside the chart's `environments.domains.allowed`, a
  public suffix, the console's host, a zone's apex, and a domain or an entry mapped already. The
  page of a domain shows the CNAME record to make, with a guide per DNS provider, and what to
  change. EHOS checks the record at the name servers of the domain until it is correct. The new
  capability `ehos.domain.manage` is granted by `ehos.administrator` alone, and EHOS records each
  mapping and removal. EHOS refuses to remove a production environment that has a mapped domain:
  remove the mapping first.
- A mapped domain shows its application. Once the DNS record is correct, EHOS gives the domain to
  the cluster, and Let's Encrypt issues its certificate. EHOS then moves the application to the
  domain and its sign-in with it, and the application's own address stops. A mapping of another
  public entry keeps the entry's own address. The console shows each state: **Waiting for DNS**,
  **Issuing**, **Switching**, **Active**, **Failed** with cert-manager's reason, **Lost** when the
  DNS record of an active domain changes, and **Removing** while EHOS moves the application back
  to its own address before the mapping goes. `/api/v1/domains` gives the state in `state`, the
  reason in `failure`, and `removing`.

### Changed

- The console's page of the installation's DNS records shows the records first. It lists the
  application addresses without a certificate a moment later, and EHOS reads their certificates
  from the cluster one time for each view of the page, not two.

### Fixed

- If the Kubernetes API answers a list with no items (`"items": null`), EHOS reads an empty list.
  Before, the list of environments failed, and the installation's page showed an error.
- If the Kubernetes API answers a list request without a list, EHOS shows an error, and the
  operator and the governance plane try that step again later. Before, the operator, the
  removal of deployments and the list of environments read it as an empty list.
- If EHOS refuses the quota or the limits on the page of an environment, the fields keep the
  values that you typed. Correct the refused value and save again.
- A refusal that asks you to wait 1 second says "1 second", not "1 seconds": too many calls
  to the API, and a DNS check of the installation's domain less than a minute after the last.
- A refusal of the API that names a value with `%{…}` in it shows the value as you sent it.
- If the Kubernetes API server accepts a connection and does not answer, EHOS now stops each
  attempt to connect after 2 seconds, and the call fails with a timeout. Before, a new connection
  waited 30 seconds. Calls made together still wait for each other's connections, now 2 seconds
  for each attempt and not 30.
- A mail agreement on the installation's page is no longer refused when the application's active
  deployment and a deployment on its way ask together for more than 8 reply domains. An agreement
  now covers what the active deployment asks. A reply domain or a wider level that a later
  deployment adds is agreed to after that deployment is active.
- When EHOS removes a deployment, the operator now deletes the route of each entry before its
  Service. If a pass stops between the two, no route is left that sends requests to a Service
  that is gone.
- An installation that sets `EHOS_ENVIRONMENT_QUOTA` without the chart, and gives no ceiling in
  `EHOS_EPHEMERAL`, now holds ephemeral environments to the quota of production that it set. Before,
  EHOS used the default quota of the chart. An installation from the chart does not change.
- The history of an application on the console says why EHOS refused a deployment to an ephemeral
  environment of another application. Before, it showed the code `not_its_environment`.
- If EHOS refuses to delete a secret because a deployment uses it, the refusal names that
  deployment. Before, the list of deployments was empty when the deployment stopped at that
  moment.

### Security

- A `DATABASE_URL` that EHOS cannot read stops the start with an error that names the variable,
  and no longer shows the password of the database.
- EHOS no longer follows a redirect from the log store, so a query does not go to another host.
- If EHOS runs from a checkout and cannot read its kubeconfig file, its error no longer shows
  values from the file. The error names the file, the context and the kind of failure. An
  installation from the chart reads no kubeconfig file.
- An error when EHOS reads its settings at start no longer shows all the variables of the
  environment. The grants and reclaim jobs name a missing variable and do not show the password of
  the database. The SMTP settings that EHOS refuses no longer show their value.
- EHOS no longer follows a redirect from OpenBao, so its token does not go to another host.
- An earlier version could write secrets into the logs of its pods in these errors:
  - an error at start: the variables of the governance plane, with `DATABASE_URL`,
    `DATABASE_PASSWORD`, `SECRET_KEY_BASE` and `SMTP_PASSWORD`;
  - an error in the grants or reclaim job of an environment: `PGPASSWORD`, the password of the
    owner role of the database of the application in that environment.

  EHOS's log store keeps the logs of the pods, 7 days by default (`telemetry.store.retention`),
  and sends them to `telemetry.destination` if it is set. If such an error is in those logs or in
  `kubectl logs`, change those secrets. EHOS has no command yet that changes the password of an
  owner role.
- The redirects that EHOS no longer follows wrote nothing into the logs, and need no change of a
  secret.

## [0.27.0] - 2026-11-08

### Added

- A person who forgot their password selects **Forgot your password?** on the log-in page. EHOS
  mails them a link that works for 1 hour and sets a new password. Their old password works until
  then. A people manager can have EHOS send the same link from the person's page, with
  `POST /api/v1/people/:id/password-reset` or with `ehosctl people reset-password`
  (EmpoweredHouse/ehos-tools#844). Without email, EHOS refuses the reset. The log-in page now
  records the refusals of a request for a link within a bound, and makes the link after it
  answers.
- `docs/INSTALLING.md` says how an installation that runs with its own CA moves to public
  certificates at a host of the company's own, with `ehosctl install --host <host>
  --public-certificates`: what the two runs do, what a move refuses, and what pipelines and people
  change after it.
- An environment template keeps, for each application, role entries and a people agreement given
  in advance. A role entry names a person and a role of the application. A person who manages the
  role bindings of the application sets and removes role entries. A person who manages people for
  the whole platform sets and withdraws the people agreement. An application can have at most 200
  role entries on one environment template. EHOS refuses to remove an environment template that
  holds role entries or a people agreement. The API has them under
  `/api/v1/applications/:name/templates/:template/role-entries` and `…/people`.
- When a version is first in force in an ephemeral environment, the environment gets the role
  entries of its environment template for its application as role bindings. EHOS skips an entry if
  the version does not have the role, if the person who set the entry no longer manages the role
  bindings of the application, or if the person of the entry is disabled or has not joined. The
  audit record names each role binding and each skipped entry with the reason. A later change to
  the environment template does not change the role bindings of the environment. A role binding
  from the environment template gives no right to grant or revoke roles through the application.
  If a person who manages role bindings binds the same role by hand, the role binding gives that
  right, and the audit record names the environment template.
- When a person deploys a version that asks to read people to an ephemeral environment, the
  environment gets the people agreement of its environment template for the application. A
  deployment by a pipeline does not give it. EHOS does not give it if the person who gave it in
  advance no longer manages people for the whole platform, or if a people agreement for the
  application was withdrawn in that environment before. The application reads people through it
  only while the deployment in force was made by a person. A withdrawn people agreement stays
  withdrawn for every later deployment in the environment.
- `POST /api/v1/environments` takes `template_entries: false` for an ephemeral environment. The
  environment then gets neither the role entries nor the people agreement of its environment
  template. The environment keeps this choice, and the API shows it as `template_entries`.
- A person invited by mail gets a link that works for 7 days. The link opens a page where the
  person sets a password and creates their account in one step. An invitation from an application
  names the application. After the person signs in, someone who cannot open the console goes to
  their application: the one that invited them, or their only one. A person invited into the
  installation can continue without a password.
- The log-in page sends at most 3 links in an hour to one person. EHOS refuses more and records the
  refusal as `too_many_links`.
- The server modules open port 53, over UDP and TCP, on a server with public certificates
  (`public_certificates`), so that Let's Encrypt can read the console's DNS-01 record from acme-dns.
  `ehosctl server up --public-certificates` sets it.
- The chart takes `environments.domains.allowed`: the company's own domains, such as
  `client.example`, at which an application can answer in a production environment. The chart
  refuses a value that is not a lowercase domain of two or more labels, or that is the console's
  host or under it. The list needs `publicCertificates.enabled` and
  `environments.ingress.httpsOnly`. Plain HTTP to each allowed domain is redirected to HTTPS.
  Admission policies refuse a route, a certificate or an HTTP-01 challenge for a domain of the
  company's own that is not on the list. A person cannot map a domain yet: the console and EHOS's
  API will make mappings.
- The operator serves a domain that the `EhosDeployment` maps to a public entry: a route of its own
  beside the entry's address, `PHX_HOST` set to the domain once the mapping is switched, and the
  address withdrawn once that rollout is complete. It reports the certificate of each domain in the
  deployment's status.
- The console has a page for the DNS records of an installation with public certificates, under
  **Installation**, **DNS records**. It shows each of the seven records with its value, a button
  that copies it, and what it is for. A tab for Route 53, Cloud DNS, Cloudflare, GoDaddy or
  another DNS provider shows how that provider takes the name and the value. Beside each record is its state at
  the name servers of the company from the last check, and what to change if it is not right. The
  page also lists each address of an application that has no certificate yet. EHOS checks the
  records each day, and **Check records now** checks them at once.
  `GET /api/v1/installation/domain` and `POST /api/v1/installation/domain/check` give the same.
- The chart takes `publicCertificates.records`, the values of the DNS records that the installer
  printed, and gives them to the governance plane. With public certificates, the governance plane
  can reach port 53 of public addresses to ask the name servers of the company, and can list the
  certificates of the addresses.

### Changed

- **Breaking:** the chart refuses `governance.url.scheme: http` while
  `governance.ingress.tls.secretName` is set, and EHOS does not start with `PHX_URL_SCHEME=http`
  while `EHOS_TLS_DIR` is set. The console then answers over HTTPS, and its cookies there would not
  be `Secure`. Set the scheme to `https`.
- If you may remove an ephemeral environment of no application, the list at the count and the
  Environments list show **Remove** for it. **Remove** opens the page of the environment, which
  says whose deployments go with it.

### Fixed

- A role that an application grants to a person who has not joined now ends each of their
  sign-in links, as a role binding made in the console does, also when the grant mails no new
  invitation link. Their invitation links stay, unless the grant mails a new one.
- A person who sets their password while a people manager invites them again no longer makes one
  of the two fail with an error. A sign-in link that setting the password ended no longer signs
  the person in.
- If an ephemeral environment that a list shows is removed and another is made under its name,
  **Remove** in that list no longer removes the new one. The removal is refused, and the new
  environment stays.
- If an ephemeral environment that the deploy page shows at the count is removed meanwhile, and
  you then remove one, the page says that a place is free and asks you to preview the deployment
  again. Before, it still showed the count and offered that environment.

## [0.26.0] - 2026-11-05

### Added

- The chart can issue the console's certificate and every application address's certificate from
  a public ACME server, Let's Encrypt by default, with `publicCertificates.enabled`. The console's
  certificate comes by DNS-01 through acme-dns, and each address's by HTTP-01 through Traefik, from
  two ACME accounts. Admission policies refuse a certificate from either account for any other name
  or namespace, and hold cert-manager's HTTP-01 solver to its pinned image. Without the value the
  chart makes none of this. The installer does not turn it on yet.

### Changed

- The image of EHOS does not contain the developer tools of eh-os or the `ehos_platform` package.
  Only a developer or CI runs them, from a checkout of eh-os.
- **Breaking:** over HTTPS, the console's session cookie is `__Host-ehos_key` and the cookie that
  remembers a person is `__Host-ehos_web_person_remember_me`. Another site under the same parent
  domain cannot set a cookie with that prefix. After the upgrade, each person signs in again once.
- The page of an application opens on its Builds tab. The tabs are Builds, Roles and Ephemeral
  secrets, then the environments. Production is the first environment, apart from the ephemeral
  environments. Each ephemeral environment shows when it expires. The Roles tab has its own
  address, `?tab=roles`. After a person uploads an application manifest, the page opens on the
  Roles tab.
- On the Roles tab, the roles of a version open in a row under the version, the width of the table.
- If EHOS refuses a new ephemeral environment at the maximum number, the table of the ephemeral
  environments that count fits the page. Each build shows on one line, with a link to the build on
  the Builds tab of its application. **Remove** opens the typed confirmation under the table.
- On the Environments page, the name and the expiry of an environment stay on one line. **Remove**
  opens the typed confirmation under the list, not in the row of the environment.
- Where the console shows what GitHub's token named of a build or a deployment, a pull request
  links to the pull request on GitHub, as the commit and the run do.
- On the Builds tab, a build that runs in an ephemeral environment shows **Remove** and the name of
  that environment, not **Deploy to an ephemeral environment**. The typed confirmation opens under
  the list of builds.
- On the Trusted repositories page, **Stop trusting** stays on one line at the end of its row.
- The Applications page says that its first application manifest registers a new application,
  before a person trusts its repository, and that a person deploys a build from the Builds tab.
  Its button is **Register an application**, not **Upload a manifest**.
- If EHOS refuses a value in a form of the console, the console shows the reason under the field
  of that value. This applies to the forms that set a secret, refuse a promotion, break the readers
  of a promotion, extend or remove an environment, set a quota and limits, choose a resource and
  issue a credential. After a refusal, the form of a secret keeps neither the name nor the value.
- The forms that deploy a version, bind roles, change an environment template, set the class of a
  resource, invite a person and check an `ehos.yaml` show the reason for a refused value under its
  field too.

## [0.25.0] - 2026-11-04

### Added

- When the chart gives the installation a name, `/.well-known/openid-configuration` has it as
  `ehos_installation_name`. An `ehosctl` that reads it can keep an installation that it does not
  know yet under that name.
- The sign-in page says which installation a person signs in to: "Sign in to office".
- The browser tab of the console shows the EmpoweredHouse icon, from `ehos_design` 0.6.0.
- The console shows the name of the installation under "EHOS Console" on each page, and before the
  title of each page in the browser tab. The name is the chart's `installation.name`, or the host of
  the console when the chart gives none. A person who is not signed in sees it too.
- `GET /api/v1/role-bindings/roles` lists the platform roles as the Role bindings page describes
  them: what each role is for, the roles that it includes, where it can be bound, and the
  capabilities that it grants. Each person and agent with a credential can read it.
- Each role binding that `GET /api/v1/role-bindings` lists has `included_by`: the other role
  binding of the same principal that makes it add nothing, or null.
- If EHOS refuses a new ephemeral environment because the application or the installation has
  the maximum number, the refusal lists the ephemeral environments that count. Each has its name,
  its application, when it expires and the build that runs there. The Environments page shows the
  list under the form, and the answer of `POST /api/v1/environments` has it as `environments`,
  with the maximum as `cap`. The list has at most 20 environments. A build shows only to a person
  who can read the builds of its application. A pipeline gets no list, except that the run of a
  pull request gets its own environment, without its build, if that environment counts.
- The deploy page for a build can create a new ephemeral environment for it. Choose
  **A new ephemeral environment**, give its name and environment template, and select
  **Create environment and preview**. EHOS creates the environment first. If EHOS then refuses the
  deployment, the environment stays until it expires. If the application or the installation has
  the maximum number of ephemeral environments, the page lists them, each with **Remove
  environment** where you can remove it.
- The deploy page says when a deployment withdraws a promotion that waits for the candidate
  there, and when a pull request's pipeline can deploy over or remove the environment.
- The Environments page has **Remove environment** for each ephemeral environment that you can
  remove. You type its name to remove it, as on its own page.
- The Builds tab of an application shows the ephemeral environments where each build runs.

### Changed

- A call to a path that EHOS's API does not have, under `/api/v1` or `/api`, gets the refusal
  `no_route`, as JSON with the method and the path, whatever the call accepts. Before, it got an
  error page without a code. A call to such a path without a credential gets 401, as a call to a
  route of the API does.
- Three refusal codes of EHOS's API say what to do in the words of the glossary: `unknown_key`
  and `no_keys` say to try later if a new sign-in does not help, and `no_console` says to ask a
  person who manages role bindings.

- The API refuses a deployment, a secret, a reading of logs, a GitHub account, a landscape and a
  listing of role bindings with new sentences, in the words of the console page that does the
  same. A sentence of the API also names what a terminal cannot see on the page, such as the
  capability to ask for, and does not tell you to reload a page. The refusal codes stay the same.

- The console's Bindings page is now Role bindings. It describes each platform role in one or two
  sentences, and says which other roles each role includes. If a person holds a role that
  includes another, the form and the person's page mark the other role as one that adds nothing.
- Every page of the console says what it shows, what an action does and what to do after a
  refusal in short sentences, with the words of the glossary: buttons name their action, a
  confirmation says whether the action can be undone, and an empty list says how something gets
  into it. The navigation names Environment templates and Audit record, the account pages say
  Sign in and Sign out, and some refusals that the API returns too are worded anew.
- A refused review of a version (`GET …/versions/:digest/review`, `ehosctl apps review`) says
  in new words what is needed. The record of a review refused in another application's ephemeral
  environment keeps the application, digest and environment given
  ([#1139](https://github.com/EmpoweredHouse/eh-os/issues/1139)).

### Removed

- The console no longer serves the icon of Phoenix at `/favicon.ico`.
- **Breaking:** `POST /api/v1/applications/:name/versions/:digest/activate` is gone. In 0.24.0 it
  answered every call `410 deployment_required`; now the route does not exist, and a call gets
  404. A deployment puts a version in force. In production, ask for a promotion of a candidate
  ([D-154](docs/adr/0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md),
  [#1142](https://github.com/EmpoweredHouse/eh-os/issues/1142)).

### Fixed

- On the pages of a promotion and a deployment, the capabilities that are added or removed, and
  the capabilities of the roles that are added or change, show their label, kind and name in
  columns again. Before, the console showed each word on its own line.

### Security

- Ecto 3.14.3, from 3.14.2, for EEF-CVE-2026-118391: a query that interpolates a JSON path or a
  splice list made a new entry in Ecto's query cache for each value, so the cache could grow
  without a bound. EHOS's queries use neither.

## [0.24.0] - 2026-11-01

### Added

- A promotion, once requested, mails the people it waits for, with a link to its review: those
  who may approve it on its application or environment, and an administrator instead only when
  nobody nearer may; never its requester nor someone who has never signed in, and nothing when it
  is asked for again
  ([D-151](docs/adr/0151-a-requested-promotion-is-mailed-to-the-nearest-of-the-people-it-waits-for-never-to-its-requester.md),
  [#1097](https://github.com/EmpoweredHouse/eh-os/issues/1097)).
- The console's menu has **GitHub accounts** under *Your access*, for anyone signed in, and
  **People** tells a people manager how many GitHub accounts wait for them to confirm, with a link
  to them ([#1094](https://github.com/EmpoweredHouse/eh-os/issues/1094)).

### Changed

- An application's **Builds** tab says what a build is, what GitHub confirms of it and what EHOS
  does not check, in shorter sentences; its empty states say how a build gets there, and its ref
  filter offers **All refs**.
- The menu entry **Promotions** is **Approvals**, for what it holds: the promotions waiting for the
  signed-in person. Its page, when nothing waits, says that promotions are asked for and listed on
  each application's page, and links the applications for whoever may open them
  ([#1095](https://github.com/EmpoweredHouse/eh-os/issues/1095)). **My roles** no longer links to
  the GitHub accounts, which the menu does.
- The **Roles** tab of an application's page says, for each environment, which version of the
  roles is in force, since when, and whether a deployment or a person who activated it by hand put
  it there, and whether the deployment in force carries the same version; a different version is
  marked. Each version is marked as the latest, in force or deployed, says how it arrived and by
  whom, and lists what changed from the version before it, with all its roles folded. Capability
  names in a narrow column are no longer broken after every letter
  ([#1129](https://github.com/EmpoweredHouse/eh-os/issues/1129)).
- The **Template defaults** tab of an application's page is **Ephemeral secrets**, under the
  heading *Secrets for ephemeral environments*. Each table has the heading *Environment template*
  with its name, and lists the ephemeral environments of the application made from it that the
  reader can open. Its button is **Set a secret**, and its texts, confirmation, messages and
  refusals say what a value there does. The Templates page's section on application secrets uses
  the same words, as does the refusal to remove an environment template that still holds such
  values, in the console and from `DELETE /api/v1/environment-templates/:name`. Its address stays
  `?tab=template-defaults`
  ([#1134](https://github.com/EmpoweredHouse/eh-os/issues/1134)).
- The only person who holds `ehos.people.manage` confirms their own GitHub account's claim, in the
  console and through `POST /api/v1/github-accounts/:id/confirm`, so an installation of one person
  links its account and its pipelines deploy; the confirmation is recorded as a self-confirmation
  (`self_confirmed`), and the claims waiting say whether the caller may confirm each
  (`confirmable`). While another person holds it, one's own claim is still refused as `self`
  ([D-152](docs/adr/0152-a-people-manager-confirms-their-own-github-account-only-when-nobody-else-may-and-it-is-recorded-as-a-self-confirmation.md),
  [#1092](https://github.com/EmpoweredHouse/eh-os/issues/1092)).
- The **Landscape** page and the architecture pages say *event* where they said *fact*, because
  *event* is the word of eh-os-contract's glossary. An application publishes an event that
  another subscribes to
  ([#1109](https://github.com/EmpoweredHouse/eh-os/issues/1109)).

### Removed

- **Breaking:** nobody puts a version of an application's roles in force by hand any more: only a
  deployment does, in production a promotion's. The application page's Roles tab has no "Put
  another version in force", and `POST /api/v1/applications/:name/versions/:digest/activate`
  answers every call `410 deployment_required` for this release and goes in the next. Deploy the
  version instead, or ask for a promotion in production. To take a capability away without a
  deployment, remove the role bindings that grant it: credentials issued from then on do not grant
  it, and one issued before keeps it until it expires, within ten minutes. A version activated by hand stays in force until the next
  deployment there, and the Roles tab marks it. The review of a version no longer has `hosts_kept`
  ([D-154](docs/adr/0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md),
  [#1133](https://github.com/EmpoweredHouse/eh-os/issues/1133)).

### Security

- phoenix_html 4.4.0, from 4.3.0, for EEF-CVE-2026-117645: `Phoenix.HTML.attributes_escape/1`
  escaped an attribute's value but not its name, so a name taken from a request could add
  attributes and script to a page. EHOS's pages name their attributes in their code, never from a
  request.
- jsv 0.26.2, from 0.25.0, for EEF-CVE-2026-117680: jsv treated a regular expression that ran out of
  its match budget as no match, so a key could pass `patternProperties` unchecked. EHOS checks each
  application's `ehos.yaml` and bundle with jsv when they are submitted.

## [0.23.0] - 2026-10-29

### Added

- `GET /api/v1/landscape/environments` lists the environments whose landscape the caller may
  read, as the console's landscape page offers them, for `ehosctl landscape` without `--env`
  ([ehos-tools#546](https://github.com/EmpoweredHouse/ehos-tools/issues/546)).
- `POST /api/v1/mail` takes an `Idempotency-Key` header, so a workload can send a call cut off on
  the way again without mailing anyone twice: for 24 hours a repeat with the same key and body
  sends nothing and answers what the first call sent; another body is refused
  `idempotency_key_reused`, and a repeat while the first sends `idempotency_key_in_progress`, or
  once it never ended `idempotency_key_abandoned` (D-147, #1016).

### Changed

- In a deployment's graph, the explorer has one path, with the domain's processes as a step beside
  it, says in a line what each place shows, and no longer offers the "Engineering" / "Owner"
  switch; there and on an environment's landscape, the panel says each element in the client's
  words and folds what the code says of it under "Technical details"
  ([eh-os-contract#490](https://github.com/EmpoweredHouse/eh-os-contract/issues/490)).
- On an environment's landscape and in a deployment's graph, the zoom is one button in the
  picture's corner, whose menu holds "Closer", "Farther", "Readable" and "Whole picture", rather
  than a row of buttons over the picture; Escape closes the menu alone
  ([eh-os-contract#489](https://github.com/EmpoweredHouse/eh-os-contract/issues/489)).
- On an environment's landscape, and in a deployment's graph, a box that opens something — its
  domain, its application's page, a contract, a unit or a process — ends its title in a mark, "›",
  and shows when pointed at or reached by the keyboard; a domain's box on the landscape with
  nothing published or subscribed says so inside it; and such an empty box no longer widens by a
  pixel, laying the picture out again, each time the page is updated
  ([eh-os-contract#488](https://github.com/EmpoweredHouse/eh-os-contract/issues/488)).
- The console's menu has a Landscape page, where the reader chooses the environment; an
  application's tab opens it with the application's box selected and in view, and says when the
  application's deployment there sent no graph documents and how one sends them. An environment's
  `/environments/NAME/landscape` leads there (#1079).
- An environment's landscape draws an application whose active deployment sent no graph documents,
  or none of a version EHOS reads, as a dashed box of its own, "no graph described", that opens
  the application's page, instead of only naming it in a sentence under the picture (#1078).
  `GET /api/v1/environments/:name/landscape` answers such applications as the landscape's
  `nodes.application`, and the deployment of each in `deployments`; `beside` still names them.
- A new server runs Kubernetes 1.37 (k3s `v1.37.1+k3s1`), on which a policy of EHOS's admission
  made again no longer refuses every new environment's pods until the API server restarts, as on
  1.36 (D-148, #923). A server made before keeps its k3s: D-148 says how to move it by hand.
- **Breaking:** `mix ehos.cluster up` and `deploy` refuse a local cluster that runs an older k3s than
  `deploy/k3d/ehos.yaml` pins, since k3d cannot move a cluster that exists to another image: run
  `mix ehos.cluster down`, then `up` (D-148).
- **Breaking:** the chart refuses a `dataResources.postgres` instance before PostgreSQL 16, one
  named with the prefix `ehos-`, one whose connections do not fit within its `max_connections`, and
  `parameters` setting `reserved_connections`, `authentication_timeout` or
  `max_prepared_transactions`, which EHOS now keeps; the operator writes no database role on an
  instance before 16 (D-149, #1073).
- Each data instance keeps connections for its applications, 40 unless its `dataResources.postgres`
  entry names `reservedConnections` (more than 3), beside a share for people's database sessions
  once EHOS opens them, `sessionConnections`, 10 unless named; it times out a sign-in after 5
  seconds, logs each sign-in with its role, and prepares no transaction. The upgrade restarts each
  instance once (D-149, #1073).
- Each instance with an application bound to it has the role `ehos_sessions`, through which EHOS
  will make and drop people's database sessions' roles. It may make roles; end any connection on
  the instance but a superuser's, the applications' included; and take up to 3 of the connections
  kept for applications. It may read and write every table, and use every sequence, of each
  application bound on the instance, and grant the same. Its password is in the Secret
  `ehos-sessions-<instance>` in `ehos-data` (D-116, D-149, D-150, #1073).
- An application's runtime role, no longer every role, may call the routines its migrations make
  (D-116, #1073).
- The 60 build registrations a minute are counted per application and ref, and a person's per
  application and person, with at most 240 of the application, so one pull request's workflow can no longer use up `main`'s and stop its
  builds being registered for a minute (D-146, amended; #1033).
- A caller reads one deployment's or build registration's parts at a time on each node of the
  governance plane, a pipeline's deployment identity four, and is answered 429 `too_many_calls`
  past it, so one caller's many large bodies at once no longer risk the governance plane's memory
  (#1033).

### Fixed

- A promotion asked for while production's newest deployment was still pending or starting links
  GitHub's comparison from that deployment's commit, not the one it replaces; and if that
  deployment then fails or is withdrawn, a promotion that waits compares with what production runs
  (#1015).

### Security

- Bandit 1.14.1, from 1.14.0, for EEF-CVE-2026-116078: HTTP/2 request bodies made of one-byte DATA
  frames amplified Bandit's memory use. EHOS serves HTTP/1.1 alone, which this does not reach; the
  same release stops an `Accept-Encoding` q-value with a very long integer part from answering 500,
  which HTTP/1.1 does reach.

## [0.22.0] - 2026-10-27

### Added

- An application's builds: its CI registers each build it publishes with
  `POST /api/v1/applications/:name/builds`. A build is the image, pinned by digest, the bundle
  `mix eh_os_contract.bundle` wrote (its manifest, graph documents and `bundle.json`, each checked
  against its size and SHA-256), and the commit, ref and run GitHub's token names, never what the
  request says. A person may register one too, stated by them. One build is kept per run attempt,
  and at most 60 registrations a minute are taken per application. `GET
  /api/v1/applications/:name/builds` lists them, newest first, by ref, and EHOS serves the
  bundle's schema at `/schemas/ehos.bundle/v1.json` (D-146, #1032).
- A build that no deployment names is removed 30 days after it was registered, or as its ref's
  51st unused build, oldest first, with the graph documents nothing else keeps, by the governance
  plane itself every ten minutes and recorded as `build.expire` (D-146, #1032).
- A deployment can name a build in place of its files:
  `POST /api/v1/deployments?environment=E&application=A&build=…`, with a build's id, a commit, or
  `latest` and a `ref` in full (`refs/heads/main`). A commit and `latest` resolve among the builds
  GitHub's token named, to the highest run and then attempt, within `repository` when builds of
  more than one match. The deployment is decided as one from the same files, is named as its build
  is, and keeps it, as its promotion to production does; a deployment's answer and an
  application's history give its `build`. A build a deployment names is kept for good (D-146,
  #1037).
- The application's page has a Builds tab: the builds its CI registered, newest first and by ref,
  each with its commit and run linked from GitHub's token and its title, author and time as the
  run stated them. "Deploy to an ephemeral environment" opens the deploy page for that build, which
  offers the application's own ephemeral environments where the person may deploy, previews the
  build's manifest there and deploys the build once confirmed (D-146, #1045).
- Wherever a version is listed (candidates, a promotion's review, "In force", "Before"), a
  deployment made from a build shows the build: its commit and run from GitHub's token, linked,
  and its title, author and time as the run stated them. A promotion's review lists the commits
  between production's and the candidate's, as the candidate's run stated them, when production's
  commit is among them; `GET /api/v1/promotions/:id` gives them as `changes`, and the candidate's
  `build` (D-146, #1045).
- An environment that is not ephemeral can be given its own quota and limits, on its page in the
  console and with `PATCH /api/v1/environments/:name`, by whoever holds `ehos.environment.manage`:
  merged over the chart's, within the chart's new `environments.ceiling`, which is empty by default
  and then `environments.quota`. Each change is recorded as `environment_quota.set`, with what it
  was and what it became. A quota lowered below what is deployed is taken, and the answer's
  `no_longer_fit`, the page and the record name the applications whose next deployment no longer
  fits; an ephemeral environment is refused, `ephemeral` (D-143, #1013).
- When the server runs short of memory, EHOS's own pods come first, then production's, then an
  ephemeral environment's. The chart installs three `PriorityClass`es:
  - `ehos-platform` for the governance plane, the operator, OpenBao, the governance plane's
    egress proxy, the log collector and store, and the PostgreSQL clusters;
  - `ehos-production` at 0, beside any pod that names no class;
  - `ehos-ephemeral` below them, evicting nothing.

  The operator gives a workload's pods, its Jobs and its egress proxy their class from the
  environment's type, and an admission policy refuses `ehos-platform` in an environment. An
  upgrade restarts every pod of EHOS's and every workload once; on a server short of memory an
  ephemeral environment's new pod may wait, and its rollout be reported stalled, until there is
  room. A PostgreSQL cluster's instances take their class at their next restart, which
  CloudNativePG does not make for it: `kubectl annotate clusters.postgresql.cnpg.io -n ehos-data
  shared kubectl.kubernetes.io/restartedAt="$(date -u +%FT%TZ)" --overwrite`, and the same for
  `trial` and, in `ehos-system`, `ehos-governance-db`, restarts one, which a cluster of one
  instance is down for. An uninstall keeps the three classes (D-143, #1039).

### Changed

- **Breaking:** an environment's limits may no longer give a CPU limit: the chart, a template and
  an environment's own refuse `cpu` under `default` or `max`, which made a container asking for
  more CPU invalid. The operator drops such a limit from an environment it applies (D-143, #1013).
- A ceiling lowered below what an environment was given no longer leaves its object refused
  (`QuotaRefused`) and its namespace as it was: the operator applies the ceiling's values, holds
  the limits within them, and says so in the object's `QuotaClamped` condition, and on the
  environment's page. The governance plane counts a deployment against what is applied (D-143,
  #1013).

### Fixed

- A quota or a container's limit a fraction of a thousandth above its bound, such as
  `requests.cpu: "2.0004"` under a ceiling of `2`, is held to the bound: EHOS compared quantities
  rounded to thousandths, and Kubernetes stores them whole. A deployment's room counts what a pod
  takes rounded up and a quota's bound rounded down, so a deployment asking for 2 cores, with room for its
  rollout, under a quota of `3.9996` is refused, `no_room`, before Kubernetes refuses its pod
  (#1021).

## [0.21.0] - 2026-10-26

### Added

- A promotion's review links to GitHub's comparison of what production ran when it was asked for
  and the candidate, when both were deployed with a pipeline's credential from one repository, and
  otherwise says which of the two names no commit GitHub's token gave. It is part of production's
  side of the review, in the console and as `compare` in `GET /api/v1/promotions/:id`; a promotion
  keeps the deployment it compares with (D-146, #1012).
- `ehos.yaml/v7` lets a workload say how much CPU and memory it needs, in `needs.compute`: `cpu`
  is each container's request, with no CPU limit, and `memory` both its request and its limit.
  The serving container, the migration and the seed carry them; without them every container
  takes its environment's defaults, as before. A manifest that takes v7 is an `ehos.manifest/v8`.
  The check page, the review of a deployment and the preview's `compute` show what is asked (D-143,
  #1004).
- A deployment's and a promotion's review mark a host outside the installation that is the
  installation's mail relay, by its name, the aliases it leads through or an address it resolves
  to, and say that an application reaching a relay which admits the server by its address can send
  as anyone in the company's domain, around its mail agreement. The preview's `egress` entries
  carry `mail_relay`, and a promotion's review `mail_relay`, the hosts it adds that are the relay;
  an unmarked host was not found to be the relay, which does not prove it is not. Nothing is
  refused for it: a relay that requires a user, and no longer admits the server by its address, is
  what closes it (D-141, #984).

### Changed

- **Breaking:** `POST /api/v1/mail` sends an application's `html` as given. EHOS no longer
  cleans it: `<style>`, comments, classes and every inline style reach the mail program, so a
  designed layout keeps its colours, fonts and width. An application that relied on EHOS removing
  scripts, forms or frames removes them itself, or asks EHOS to refuse them with
  `"verify_html": true`: the call is then refused, `invalid`, for a script, a form, a frame, an
  object, an event attribute, a refreshing `<meta>` or an address whose scheme is not `http`,
  `https`, `mailto`, `tel` or `cid`, a UNC path included, read as a browser reads the HTML,
  comments and stylesheets included (D-140, #1023).
- The console's templates (#986): each template has one page, `/templates/:name`, where its seed
  profile, whether it is the default, its resources, quota and limits are read and changed, and
  which shows the applications that keep secret defaults on it, as far as the reader may see their
  secrets. A new template names its resources when it is created. Quota is a table beside the
  installation's values and the ceiling, and limits are fields for each resource, in place of a
  LimitRange's JSON. The list counts the applications keeping defaults on each template, and offers
  no removal it would refuse. `/templates/:name/edit` leads to the new page.
- **Breaking:** a template may no longer be named `new`, the console's page that creates one: the
  API refuses the name, 422. A template already named so keeps working, but its page is no longer
  reachable in the console; read and change it through the API (#986).
- **Breaking:** a deployment or a promotion that does not fit its environment's quota is refused
  before it reaches the cluster, `no_room`: EHOS counts one pod of each application in force there,
  the new version in place of the old, and room for one more pod for the rollout, against every key
  the quota bounds, and holds the container to the environment's limits: their most, their least,
  and the CPU limit they give. The refusal and the preview say how much is needed and how much whose
  quota holds; the preview's `room` says whether it fits, and a promotion's review what its
  candidate asks for. A rotation of a secret is never refused for it. The chart gives the governance
  plane production's quota and limits as `EHOS_ENVIRONMENT_QUOTA` (D-143, #1006). Before upgrading,
  check that each environment's quota has room for its applications' pods and one more: a deployment
  0.20.0 took may now be refused until production's `environments.quota` or `environments.limits`,
  or an ephemeral environment's template, allow it. Upgrade the chart with the image: under an older
  chart EHOS checks against the quota and limits built into it, whatever the installation set.

### Fixed

- An application's workload refused `mail.send` is recorded at most 60 times a minute for each
  reason it is refused for, where each refusal was a row: as its refused reads of the people are,
  but counted apart for each reason, so its malformed calls do not hide one beyond its agreement.
  Every refusal left out of the audit record past such a bound is now counted: each node of the
  governance plane writes to EHOS's own logs, once a minute, how many refusals of each credential
  or principal it left out, for the 100 most refused and the rest summed (#1000).
- An application's workload refused a read of the people is recorded at most 60 times a minute,
  where each refused read was a row: a workload looping on a read it may not make, as any that asks
  to send mail can now try, filled the audit record by up to the people API's 600 calls a minute.
  Its own credential refused on any other route is bounded as a person's credential it presents
  already was, at most 60 rows a minute of one credential and 60 of all the workload's, counted
  apart from the presented ones. Past the bound it is refused all the same, unrecorded. A person's
  own refused reads are each recorded, as before (#974).
- The `ehos.yaml` check and the deploy page no longer say that an application's hosts outside the
  installation are still refused: the check says that in each environment it is deployed to the
  workload is given a proxy of its own, through which a client that uses it reaches them, and the
  deploy page's needs table binds each host to that proxy (D-135, #970).
- `POST /api/v1/mail` answers a body past 8 MB under a credential that does not verify, or none,
  401 with its challenge, where it answered 413: a workload whose credential EHOS no
  longer takes, as after its keys rotate, was told its message was too large instead of to take a
  new credential (#980).
- A template in EHOS's API carries `secret_defaults`: the applications keeping secret defaults on
  it, named with how many for each whose secrets the caller may list, and the others counted, so
  `GET /api/v1/environment-templates/:name` says who holds a template whose removal is refused as
  `in_use` (#988). `ehosctl` is to show it with EmpoweredHouse/ehos-tools#470.

### Security

- jose 1.11.13, from 1.11.12, for the eight advisories published against it on 26 October 2026
  (EEF-CVE-2026-65625 to EEF-CVE-2026-65632). They concern JWE, ECDSA, RSA private keys, key
  agreement and exporting keys; EHOS decrypts no JWE and verifies only Ed25519 signatures and
  GitHub's RS256 ones, so none was found to reach it. They are fixed all the same, and
  `mix hex.audit` is clean again (#1030).
- Bandit 1.14.0, from 1.12.5, for the advisories published against it on 26 October 2026. Those
  that reach EHOS, which serves HTTP/1.1: a chunked request body sent as 1-byte chunks used many
  times its size in memory (EEF-CVE-2026-111101); a bare CR or LF in a chunk extension let a
  request be smuggled (EEF-CVE-2026-114216); a long `Content-Length` or `Host` port took quadratic
  time to parse (EEF-CVE-2026-113436); a LiveView socket could be made to hold far more than its
  message limit with 1-byte continuation frames (EEF-CVE-2026-114213), and kept receiving frames
  after the server closed it (EEF-CVE-2026-110314); and a request target's authority went
  unchecked, a large port wrapping (EEF-CVE-2026-105660), which EHOS never acted on. The HTTP/2
  ones, EEF-CVE-2026-105659 among them, are fixed too, though EHOS does not serve HTTP/2.
  `mix hex.audit` no longer lets any advisory pass (#510, #492).

## [0.20.0] - 2026-10-24

### Added

- A deployment's graph document may name its format `ehos_contract.graph.v1`, as the contract
  library writes it once it is renamed from `eh_os_contract` to `ehos_contract` (#963). EHOS still
  takes `eh_os_contract.graph.v1`, and keeps a document under either name as one document of one
  digest until EHOS moves to the renamed package, whose schema names the format by its new name.

- `ehos.yaml/v6` and `ehos.manifest/v7`: a workload may ask in `needs.mail` to send mail through
  EHOS, at `level: internal`, to people in EHOS's directory only, or `external`, to any address as
  well, with the `reply_domains` where it receives the answers (D-140, #969). A deployment's review,
  in the console and in its preview's `mail`, shows what it asks, and the `ehos.yaml` check shows
  it.

- `ehos.mail.manage`, held by the administrator: agreeing, per environment, how far an
  application may send mail through EHOS, to the company's people or to any address, and for which
  of its reply domains (D-140, #972). A deployment that asks for mail carries it to the cluster, its
  workload becomes a principal and is given a client key, and it may take a credential with OAuth's
  client credentials grant, as one that reads the people does.

- The Installation page lists, for someone who holds `ehos.mail.manage`, the applications asking to
  send mail in each environment, to agree as asked or to the company's people only, and to withdraw
  (D-140, #972). EHOS's API does the same: `GET /api/v1/mail-agreements`, and `POST` and `DELETE`
  on `/api/v1/applications/:name/environments/:environment/mail`. An application's environment tab
  shows its request and its agreement, and a deployment's review says what it widens, narrows, adds
  or stops of mail against the deployment in force, in the console and in its preview's
  `mail_in_force`.

- `POST /api/v1/mail`: an application's workload sends mail through EHOS, as far as its mail
  agreement allows: to people in EHOS's directory by their id, and under `external` to any address;
  one message to each recipient, from `MAIL_FROM` under the application's name; its own subject, text
  and cleaned HTML, a reply address and the ids it answers (D-140, #976). The answer gives each
  recipient's `message_id` and the relay's response. At most 60 calls a minute and 1000 messages a
  day per workload; every call is recorded without its content. Up to 20 attachments, 10 MB together,
  inline ones shown in the HTML by `cid:`; executables and scripts, by name, type or first bytes,
  attached messages, ZIP archives with an encrypted or executable entry, and 7z or RAR archives are
  refused, and only this route, with a workload's credential, reads a body past 8 MB.

## [0.19.0] - 2026-10-23

### Added

- An application whose `ehos.yaml` names hosts outside the installation reaches them through a proxy
  of its own in each environment, in `ehos-egress` (D-135, #918). The proxy admits only that
  application's pods, and each host only on its own port and only by its own name, in the request
  and in the TLS handshake; a name that resolves inside the installation is refused. The workload is
  given `EHOS_EGRESS_PROXY`, `HTTPS_PROXY` and `NO_PROXY`; a client that ignores them still reaches
  nothing outside. While a stalled rollout's last spec is put back, the proxy admits only the hosts
  both specs name. The governance plane's proxy admits each of its hosts on 443 the same way.
  On a server of one node the traffic leaves from the server's public address, shared by every
  application there; `docs/INSTALLING.md` says when to give it to a service that admits its callers
  by address, and when to take it back.
- The chart makes `ehos-egress`, the namespace where each application that names a host outside the
  installation gets a proxy of its own (D-135, #918). It denies everything by default, and
  admission lets no service account but EHOS's operator and kube-system's, Kubernetes' own
  controllers among them, write there; the operator writes only a proxy's labelled objects, whose
  rules reach only DNS and public addresses.
- An environment's landscape says how many applications running there it leaves out for its reader,
  and names none of them (D-137, #942): the console's page says it beside the picture, with a link
  to My roles, and `GET /api/v1/environments/:name/landscape` answers it as
  `beside.hidden_applications`.

### Changed

- **Breaking:** on AWS and GCP, the server's module asks the provider to refuse deleting it from its
  console, its API or its CLI. On GCP that stops a `tofu destroy` run by hand at the server too,
  after it has removed the firewall rules, until `ehosctl server down`, or `up --replace` replacing
  the server, lifts the protection, as `ehosctl` 0.25 does: with an older `ehosctl`, `down` on GCP
  leaves the server running, unreachable and billed, so move to 0.25 before these modules. On AWS,
  OpenTofu lifts it as it terminates the server. A server made by an earlier release is protected
  once `ehosctl server up --version` moves it to these modules. Oracle and OVHcloud have no such
  protection on an instance, and their modules say so
  ([ehos-tools#430](https://github.com/EmpoweredHouse/ehos-tools/issues/430)).
- The colour theme moved from the console's top bar to a new System settings page, which the
  account menu opens beside Account settings (until now Settings); someone signed out still finds
  the theme in the top bar.
- The People page lists the email before the name, and a people manager edits someone on a view of
  their own, opened by Edit on their row: their name, then signing out their terminals and
  disabling or re-enabling them, in place of the row's Rename, Sign out terminals and Disable.
- The page of a deployment's domain says how to go down: click a contract, then Open this contract,
  then a unit for its lifecycle, and is titled by the domain and its application; the contracts
  the deployment did not carry are named as not drawn (#890).
- An activation of a version that names other hosts outside the installation than the deployment in
  force there is refused, `hosts_not_deployed` (409 in the API), in the console, the API and
  `ehosctl` alike: only a deployment changes those hosts, so the version is deployed instead (D-135,
  #902). The console's review says so in place of its Activate button, and the API's review gives
  `hosts_kept`. The refusal's record names the hosts on each side, and a secret rotation's record
  the hosts it puts in force again.

### Fixed

- A deployment whose grants Job, or reclaim Job, has a pod no node has room for says so, with the
  scheduler's reason, as `GrantsUnschedulable` or `ReclaimUnschedulable`, where it said only that
  the Job was running (#892). On a one-CPU server that pod waits until the Job's ten minutes run out,
  and the Job is run again later, so every step after it waits for as long as the node is full. A
  binding granted before whose grants Job ran out of them says so, rather than that its logs say
  why.

### Security

- plug_crypto 2.2.1, from 2.2.0, for EEF-CVE-2026-105963: a LiveView session token of the wrong
  type, which any client can send when it joins `/live`, made the error it raised carry the
  installation's secret key base into the log. 2.2.1 refuses such a token as invalid.
- **Breaking:** the governance plane's egress proxy checks the name a tunnel's TLS asks for as well
  as the name it was opened to, and refuses a tunnel whose TLS names no host, so GitHub's API behind
  the token host's front end is no longer reachable through it (D-135, #692). The proxy is now Squid
  built with OpenSSL, inside EHOS's own image, pinned with it; `governance.egress.proxy.imageName`
  is gone. A host it refuses now meets a certificate the client does not trust, where it answered
  403; its log still says `TCP_DENIED`.
- Code run in the operator can no longer open a connection outside the installation from a pod it
  makes in an environment once that pod's network rules hold (D-136, #912). Two admission policies
  hold every network rule the operator writes there to the peers EHOS names, the environment's own
  pods, the DNS pods, the ingress controller's, the log collector's and a data resource's
  instances, never an address, and keep the environment's `ehos-default-deny`, without which no
  pod runs there. What remains: DNS and the log collector's destination, as for every pod; a new
  pod's first moment, before its rules hold, which the operator can use on purpose with a pod of
  its own each time (G-23); and publishing a pod at an address to serve what it read (#915).

## [0.18.0] - 2026-10-22

### Added

- A deployment may carry its contracts' and process modules' graph documents beside its domains',
  up to 512 documents and 32 MiB in all (D-134, #884). Each is refused, with the deployment,
  unless the domain's document it carries names it; the landscape still draws only the domains'.
- From an environment's landscape, a box's domain, or a contract in it, opens on a page of the
  deployment it is drawn from: its contracts and process modules, and from there a contract's
  commands, events, rules, read models and queries, a unit's lifecycle and a process's stages, as
  the application's own dashboard draws them, without the log's numbers (D-134, #890). The
  deployment in force on an application's page links there too, when it carried them. Whoever may
  see the application there may open it. `GET /api/v1/applications/:name/deployments/:id/graph`
  lists what a deployment carried and `…/graph/:kind/:ref` answers one document; the landscape's
  answer names the deployment each box is drawn from.
- `ehos.yaml/v5` names, in `needs.egress`, the hosts outside the installation an application
  reaches, each by its DNS name and port, 443 when left out; an address, a pattern such as
  `*.example.org`, a name only a network inside answers, such as `*.svc.cluster.local` or
  `metadata.google.internal`, or a host named twice is refused (D-135, #889). The hosts are part of the
  application's authority: a deployment or a promotion that adds, removes or changes one needs
  `ehos.application.register`, and its review names the hosts added and removed. A manifest
  carrying an `ehos.yaml/v5` is an `ehos.manifest/v6`. Nothing reaches the hosts yet: the proxy
  that will is still being built (#883). The schema is served at `/schemas/ehos.yaml/v5.json`.
- A deployment shows, records and carries the hosts outside the installation its manifest names
  (D-135, #898): the deploy page's needs and its preview's `egress` in the API list them, the
  decision's record names them, the application's versions list each version's hosts, in the
  console and in the versions API's `egress`, and the `EhosDeployment` carries them, refused by
  the cluster when a host is reserved, named twice or past 32. A promotion that changes them waits
  for an approver who holds `ehos.application.register`, as for any change of authority.
- A promotion is refused, at its request and at its approval, when the candidate would stop
  publishing a name another application in that production environment subscribes to, as their
  graph documents declare it (D-132, #725). Keep publishing the old version beside the new one
  until its readers move, or move them first. A request may break its readers on purpose, with a
  reason (`"break"` in the API, a form in the console); it then waits for someone who may approve
  the promotions of every application it breaks. The promotion's review says what the check
  could not settle, such as an application whose deployments sent no graph documents.

### Changed

- An environment's landscape draws a box for every application whose active deployment sent its
  domain's graph document, an empty one where its contracts publish and subscribe to nothing, in the
  console and through `GET /api/v1/environments/:name/landscape` (#900). Such an environment showed
  "Nothing here is drawn" before. The console no longer lists those domains beside the picture, and
  the API's `quiet_domains` is always empty. It stays because `ehosctl` 0.23.0 and earlier refuse an
  answer without it, but they no longer name such an application at all; the next `ehosctl` lists
  it as drawn.
- An ephemeral environment of no application, which only the release command makes, can now be
  taken down once something is deployed there (D-133, #827). Whoever holds
  `ehos.environment.manage` on the whole platform removes it, through the console, the API or
  `ehosctl env remove`, and the removal withdraws every application's deployments there, each
  recorded. One the release command makes now expires after the installation's default, or after
  the hours given as its third argument, and that person extends it with `ehosctl env extend`.
  Those made before keep no expiry.

### Fixed

- An environment's landscape lists the applications it drew, and those it left out, with no
  space before each comma.
- An `ehos.yaml` value that ends in a line break, such as an application named `office` and a
  newline, a probe path, a secret's or an endpoint's name, is refused, in every version, as its
  schema's pattern says; a graph document's value held to a pattern is too (#893).
- While EHOS is upgraded from this release to a later one, a page or a request this release
  still answers that reads a manifest of a version only the later one knows answers 503, saying
  that the upgrade is under way, instead of failing with an error (#895). An upgrade to this
  release cannot have it yet.

### Security

- Where EHOS ends the console's TLS itself, the console's LiveView socket, its WebSocket and its
  long-poll, is redirected to HTTPS over plain HTTP like every other request, instead of being
  served there (#847).
- The operator connects directly only to what it uses: the chart gives it a network rule of its own
  that admits nothing in and, out, only DNS, the cluster's API and OpenBao, so code run in it opens
  no connection of its own to a host outside the installation, the cloud's metadata service or
  another namespace's pods (#910). Rendered without the cluster, as by Argo CD, the rule admits the
  API server's port on any address unless `dataResources.apiServer` names it; and the operator can
  still reach outside through the objects it writes in an environment (#912).

## [0.17.0] - 2026-10-22

### Changed

- **Breaking:** the console's route, the redirect of applications' plain HTTP and their HSTS
  middleware move to `ehos-ingress`, the ingress controller's namespace, so the next `ehosctl`'s
  Traefik can read only that and `ehos-addresses` (D-117, #846). The console's route reaches the
  governance plane through an `ExternalName` Service there. Upgrade with `ehosctl` 0.22.0 or
  later, whose Traefik follows one from its own routes: with an older one the console does not
  answer. The operator renames the middleware in every address on its next pass; until then the
  middleware is also kept where it was, so no address loses its route on the way.
- Traefik reaches, in EHOS's namespace, only the console's two listeners, not EHOS's database,
  OpenBao or the log store; and of the cluster's pods only Traefik reaches those listeners, so no
  other pod can name a client of its choosing in the PROXY protocol header the governance plane
  believes (#846, #778).
- **Breaking:** opening the console, and signing in with `ehosctl login`, needs
  `ehos.console.use` (D-131). It is held by a new role, `ehos.member`, and implied by every other
  EHOS capability. An invitation into the installation binds `ehos.member`; a grant through an
  application never does. On upgrade, a migration binds it to everyone already on the
  installation except the people a grant brought in. Someone without it gets a bare page listing
  the applications they can open and their settings. The console's Credentials page issues them
  nothing, a terminal is neither signed in nor renewed for them, and EHOS's API refuses a
  credential of theirs issued before as `no_console` (403). Remove the binding on the bindings page
  to close the console to someone (#831).

### Fixed

- The pages a person meets signing in to and out of an application no longer show the console's
  navigation, whoever is signed in. These are the refusal, the "Sign out?" confirmation, the page
  returning to the application, and the signed-out page. A person refused an application is told
  in its terms that they have no access to it, and whom to ask: who last gave them a role there
  through an application, when someone did. They get a way back to the application and a way to
  sign in as someone else. The sign-out confirmation says which application the request names, and
  offers to stay signed in and go to it (#830).
- Every answer of the console and the API says `X-Content-Type-Options: nosniff`, so a browser
  never reads one as another type than it names. The console's pages said it before; the API's
  answers, among them the landscape with the labels applications wrote, the public keys, the static
  files, the LiveView long-poll, the redirect from plain HTTP and every error EHOS renders now say
  it too (#794).
- `POST /api/v1/deployments` and its preview answer before reading the parts of a multipart body,
  the manifest and the graph documents: a missing parameter (422), a name no environment has (404),
  and a caller who holds `ehos.application.deploy` nowhere that reaches the environment (403,
  recorded). Before, any of these was answered only after the parts were read, and a part past its
  limit was answered 413 first (#786).

## [0.16.0] - 2026-10-21

### Changed

- **Breaking:** applications' addresses move to `ehos-addresses`, a namespace of their own apart
  from the applications' secrets: each public entry's route, an `ExternalName` Service naming the
  entry's own Service, and its certificate (D-117, #828). On upgrade the operator moves each
  address, and removes its old route from the environment only once the new one has its
  certificate, so every address is served throughout. Upgrade with `ehosctl` 0.21.0 or later, whose
  CA issues there and whose Traefik follows `ExternalName` Services: with an older one, every
  address stays where it was and each deployment is not ready, saying why, until it is. Where
  cert-manager issues no certificate for the addresses, nothing holds them back, so an older
  `ehosctl` leaves them unanswered.
  An Ingress the operator writes carries its class as `kubernetes.io/ingress.class` rather than
  `spec.ingressClassName`. An installation that brings its own ingress controller must let it
  follow `ExternalName` Services and read that annotation, or its addresses go unanswered once
  moved. Certificates for the addresses come from the installation's own authority: an ACME issuer
  is not supported there.

### Added

- The review before a version is put in force says who may give more when a role others may grant
  grows, or its own grant rule widens, under a rule that does not change: "ledger.clerk may grant
  ledger.auditor, which gains ledger.close_month", in the console's reviews before an activation,
  a deployment and a promotion, and as `described.grantable_grown` in the API (#722).

### Fixed

- The log-in page, and the page of a sign-in link, no longer show the console's navigation or the
  account menu of whoever the browser is signed in as. A sign-in link that cannot be used says it
  has been used, has expired or is not valid, and offers a new one, or points to an administrator
  where the installation sends no mail, rather than asking whoever is signed in to re-authenticate.
  A link for someone else says that logging in signs out whoever is signed in, and the page after
  it says they were; the next person starts on the home page and keeps none of the previous one's
  "stay logged in". Re-authenticating for the account's settings has its own page,
  `/people/reauthenticate`, and a mistyped password or a link asked for there returns to it
  (#832).

## [0.15.0] - 2026-10-21

### Changed

- **Breaking:** a server `ehosctl server up` makes from this release's modules runs no k3s Traefik,
  and no `helm-traefik` binding to `cluster-admin`: `ehosctl` 0.19.0 and later install EHOS's own in
  `ehos-ingress` (D-117, #823). Make and install a server with `ehosctl` 0.19.0 or later; an older
  one installs no Traefik, and the server would answer on no address.
- The candidates and the promotions on an application's promotions page each say in a sentence
  what they list, as the sections of an application's page do, and an environment's tab says what
  "In force" shows when nothing is (#760).
- The sections of the other pages say in a sentence what they show too: what is deployed in an
  environment, the installation's nodes, environments and applications, your GitHub accounts,
  agents and signed-in terminals, an application's trusted repositories, a template's quota and
  limits, and an issued credential. The reviews that open on what they would change, and the
  bindings page's scopes, keep their headings alone (#817).

### Security

- **Breaking:** `telemetry.destination.endpoint` is refused as a Service in `ehos-ingress`,
  `cert-manager` or `cnpg-system`, as it is in `kube-system`: the collector would be let into every
  port of the namespace, where the ingress controller, cert-manager and CloudNativePG's operator run
  (#762). An installation that sends there names a destination elsewhere before it upgrades.
- 0.14.0's notes said the ingress controller holds no key of the console's since the governance
  plane ends its TLS (D-117, #579). Traefik is given none and routes the console's traffic unopened,
  but until the later steps of D-117 it can still read every Secret, the console's key among them
  (#762).

### Fixed

- An application's promotions page follows its deployments and the decisions on its promotions
  while it is open: the way to production marks a version in production once its deployment there
  is active, and a promotion someone else asks for, approves, refuses or withdraws shows on the
  list and on its own page, without a reload (#805).
- A person's credential exchange for a grant (D-112) is counted against that person, 60 a minute,
  and no longer against their application's client: one person asking to grant again and again
  no longer stops every other person of the application from granting, nor the application from
  reading the people, for a minute. All of one client's persons' exchanges together are taken at
  most 600 a minute. An exchange whose subject token does not verify as the client's own sign-in
  got it is still counted against the client (#777).

## [0.14.0] - 2026-10-21

### Added

- An application's promotions page shows the way to production in five steps, deployed to an
  ephemeral environment, a candidate, asked for, approved and in production, for each production
  environment, with the step its newest version is at and who moves it on. Each row of an
  environment's "Before" names the deployment that came next and what it changed (the image, the
  manifest, or only the versions of secrets), and a production deployment links the promotion
  that brought it. `GET …/deployments` gives the same as `next` and `promotion`, and
  `GET /api/v1/applications/:name/promotions` the step as `way` (#802).
- The console draws an environment's landscape, `/environments/<name>/landscape`, linked from the
  environment's page and from each environment of an application's page: its applications as one
  system, with what the picture leaves out beside it and each application named leading to its
  page, for whoever may see one of them there (D-123, #799). The code that draws it is fetched
  only by the pages that draw, so every other page's script is about 37 KB smaller, gzipped.
- A deployment shows where it came from beside its digest (D-129), in the console (candidates, a
  promotion's review, "In force", "Before") and as `source` in the API: for a pipeline's, the GitHub
  run its credential was exchanged for, with the repository, the pull request or branch, the commit
  and the run, as GitHub's token named them; for a person's, the `commit` and `ref` they give
  `POST /api/v1/deployments`, shown as stated by them. A promotion's production deployment keeps
  its candidate's. Nothing is decided on it. `GET /api/v1/promotions/:id` also gives the
  candidate's `addresses` (#772).
- `GET /api/v1/environments/:name/landscape` answers an environment's landscape: its applications
  as one system, joined from the graph documents each one's latest `active` deployment there
  carried, and beside it the applications with no `active` deployment, those that sent no
  documents, the versions of the format EHOS did not read and the domains with nothing on the wire
  (D-123, #791). A caller sees only the applications whose deployments they may read there, and of
  another only the name of a fact one of those subscribes to. Nothing joined is kept.
- A deployment through the API brings the application's graph documents with its manifest (D-123,
  #785): `POST /api/v1/deployments` takes `multipart/form-data`, first a part `manifest`, then a
  part `graph` for each domain's document, each up to 1 MiB, at most 16. EHOS keeps each document once
  for the application, and a promotion or a rotation of secrets keeps those of the deployment it is
  made from. A document that is broken, of another application's facts or one too many refuses
  the deployment, recorded with its reasons; one of a newer version of the format is skipped, and
  its number kept. A body of `application/json` is the manifest alone, as before.
- A person whose role may grant another, by a rule in their application's contract, grants it
  through their application: `POST /api/v1/role-bindings/grants` invites a person by email, or
  binds an existing person to the role, and `DELETE /api/v1/role-bindings/grants/:person/:role`
  removes that role binding (D-112, [grants-api.md](docs/grants-api.md)). Both accept only the
  credential EHOS issued for the granting person when their application exchanged the one they
  signed in with. They refuse a role beyond the rule (`beyond_rule`), an installation without mail
  (`mail_required`) and a disabled person, and record `role_binding.grant` and
  `role_binding.revoke` with the person, the workload and the rule. The sign-in link goes only by
  mail, naming the person who granted (#744).
- A role binding made by a grant keeps the rule it was made under and the workload it came
  through, and says so where bindings are listed (D-112, #798): the bindings page and a person's
  own roles show "granted by <person> through <application>, under the rule of <role>", and
  `GET /api/v1/role-bindings` answers `granted_by` for every binding and `rule` and `through` for
  one a grant made; `GET /api/v1/me/roles` answers a role's `grant`, who gave it, the rule and
  the application, and null for one bound in the console.
- A promotion to production is reviewed and decided on a page of its own,
  `/applications/<name>/promotions/<id>`; the application's promotions page only lists, and asking
  for a promotion opens its page. The address a review had before, `?promotion=<id>`, leads there
  (#764).
- The console's Installation page, now first in its navigation, and `GET /api/v1/installation`
  say which version of EHOS runs, the commit its image was built from, and when it was installed:
  `bin/migrate` records a version and commit the first time an install or upgrade runs them
  ([installation-api.md](docs/installation-api.md)).
- An application's promotions page marks an approval made without a second person as
  `self-approved`, in its list and in its review (#750).
- A governance server that starts with four eyes on promotions changed by the chart records it in
  the audit record as `installation.four_eyes`, with what it was; the Installation page and
  `GET /api/v1/installation` (`four_eyes`: `on`, `since`) say whether it holds and since when (#749).
- An application's workload can exchange the credential its sign-in got for a person for one
  addressed to EHOS, at `POST /oauth/token` (RFC 8693 token exchange, D-112,
  [grants-api.md](docs/grants-api.md)). It is issued only to the workload's own client, for a
  person signed in through it who is not disabled and whose role there carries a grant rule
  (`may_grant`); it names the person as `sub` and the workload as `act`, lives a minute at most,
  and every exchange is recorded as `credential.exchange`. EHOS's API refuses it as `presented`
  (403) on every route but the two that grant and revoke a role under a rule (#736).
- A release's OpenTofu modules make a server in OVHcloud's Public Cloud too, `deploy/tofu/ovh`
  (D-127, #742): a `d2-8` instance in `GRA11` unless given another, on a network and router of the
  installation's own, behind a floating IP that outlives it, with the credentials of a
  `clouds.yaml` entry. `ehosctl server up --provider ovh` makes it, from `ehosctl` 0.19.0. No
  OVHcloud account has run it yet.

### Changed

- An application's page calls its first tab "Roles", which says a version of the roles is not a
  deployment, and reviews an activation in the tab's place at an address of its own
  (`?activate=<version id>&activate_in=<environment id>`). Template defaults have a tab of their
  own (`?tab=template-defaults`) (#767).
- An application's page and its promotions page say under each section what it shows and what
  its buttons change: that activating a version of the roles deploys nothing, that setting a secret
  restarts the deployments that use it, in production too, and how refusing a promotion differs
  from withdrawing it. The application's own links sit above its tabs, once, and production's tab
  no longer repeats "Promote a candidate"; a long refusal reason is cut in the list and whole in
  the review (#758).
- **Breaking:** four eyes on promotions is off unless an installation turns it on (D-128): whoever
  deployed a candidate or asked for its promotion may approve it, and the approval is recorded as a
  self-approval. A new installation turns it on with `governance.promotion.fourEyes: true`
  (`ehosctl install --four-eyes`). An upgrade or a reinstall that does not give the value keeps
  what the installation had, which the chart records in the ConfigMap `ehos-governance-four-eyes`,
  kept by an uninstall, so an installation made before keeps its four eyes. Where the chart cannot
  tell, as with a tool that renders it without the cluster (`helm template`, Argo CD), four eyes
  is on unless the value says `false`.

- An agent whose owner is disabled is no longer offered for a role binding, on the Bindings page or
  in `GET /api/v1/role-bindings/principals`, and binding one is refused as naming no one (404
  `not_found` in the API) rather than as more than its owner holds, as for a disabled person
  (#726).

### Security

- **Breaking:** the governance plane ends the console's TLS itself, and Traefik passes the
  console's address through to it by SNI, unopened, so the ingress controller holds no key of the
  console's and sees none of its traffic: the keys applications fetch, sign-ins and
  administrators' sessions (D-117, #579). The chart asks cert-manager for the console's
  certificate itself, from `governance.ingress.tls.clusterIssuer` or the issuer named in
  `governance.ingress.annotations`, and the governance plane takes up a renewed one without a
  restart. Traefik names each connection's client in a PROXY protocol v2 header, and the governance
  plane holds a client to `governance.ingress.connectionsPerClient` connections (100), bounds a
  handshake to ten seconds and holds at most a thousand connections; `ehosctl` has k3s's Traefik
  keep clients' addresses for it (`externalTrafficPolicy: Local`), and where something in front
  hides them every client counts as one. Its redirect of plain HTTP and its HSTS follow the
  listener a request came in on, never `X-Forwarded-Proto`. The page for when EHOS is unavailable
  is gone, with its `unavailablePage` values: while the governance plane is down, a connection to
  the console's address fails rather than answering 503, and during the upgrade itself for the
  minute until the new governance pod is ready. An installation made before this release is
  upgraded with an `ehosctl` that hands the console's certificate over to the chart first.

### Fixed

- `mix ehos.server.check` writes Oracle's API key from the `OCI_*` variables only for a check on
  Oracle, a run with `--provider oci` or a `down` of an installation recorded there, and the
  Server check workflow hands those secrets only to a check on Oracle (#740).
- An application's **deployments from CI** page opens its **Trust a repository** form by the right
  to set a trust held when the form is opened, not when the list was last shown: someone who lost
  it meanwhile stays on the list, and someone who gained it gets the form (#708).

## [0.13.0] - 2026-10-20

### Added

- An application manifest `ehos.manifest/v5`, in which a role may name, in `may_grant`, the other
  roles of its application that a person who holds it may grant through the application (D-112).
  EHOS checks that the rule names only other roles the manifest declares, refuses rules that lead
  back to a role through others, and keeps it in the authority digest. The reviews of a version, a deployment and a promotion name the rules that
  widen and narrow (`grants_widened`, `grants_narrowed` in the API), and the application's page
  shows each role's rule. Nothing is granted under a rule yet (#721).

### Changed

- A promotion's review puts **Approve**, **Refuse…** and **Withdraw** in one row, and **Refuse…**
  opens a form for the reason in their place. An application's versions show each role folded,
  with how many capabilities it grants, and open it to list them (#710).
- **Bindings** lists each person and agent who holds a role where you manage bindings, with how
  many and where. Each has a page of their bindings by where they hold, where each is unbound.
  **Bind roles** asks where first, then lists the roles that can be bound there to choose any
  number of. Each role is its own binding, and a refusal names its role (#703).
- The PostgreSQL instance `trial`, where candidates' databases live, runs with `shared_buffers` at
  64 MB, a quarter of its 256 Mi limit, instead of PostgreSQL's 128 MB, half of it: three
  candidates at once used 178 Mi of it on a server. An upgrade restarts `trial` once, and each
  candidate loses its database for that while. Each instance in `dataResources.postgres` takes
  `parameters`, PostgreSQL's settings for it, each a single value; the chart refuses those that
  would weaken TLS or the passwords' hashing, or log the statements that set passwords (#524).

### Fixed

- Keyboard focus shows in Windows' high-contrast mode on a section that opens (**What the roles
  grant**, a version's roles) and on an audit record's details, which had shown no focus there
  (#711).
- A role can no longer be bound to a disabled person, in the console or through
  `POST /api/v1/role-bindings`, which answers `not_found` as for an id no one has. A role bound
  while they were disabled came into force when they were enabled again (#714).
- A candidate's address no longer pushes its **Promote** button out of the table (#710).
- A form whose capability is taken while it is open, an environment's resource or a resource's
  class, goes back to its page instead of being refused at each submit, and to the environments
  when the environment was removed meanwhile. The new environment's form
  reads the templates, and which is the default, each time it opens. A form's address opened by
  someone it is not offered to takes them to the page's own (#688).
- A decided promotion's review, in the console and `GET /api/v1/promotions/:id`, said an
  approved one changed no one's authority, compared with the version it had itself put in force.
  `authority`, `diff` and `described` are now against the version in force when it was asked for,
  and the console shows that version beside the one in force now. A decided promotion's
  `register.needed` is false, and a refused or withdrawn one says nothing changed (#689).
- An application's secret refused to someone no longer managing secrets leaves its form and its
  address, as does a trust refused to someone who may no longer set one, instead of being refused
  at each submit. **Environments** offers **New environment**, its types, and the applications an
  ephemeral one may be made for, by the rights held each time the list or the form is shown, not
  when the page opened; creating refused for a right no longer held opens the form again with what
  is offered now, or goes back to the list once nothing is (#699).

### Security

- **Breaking:** the governance plane connects only to what it uses: the cluster's DNS and API,
  its database, OpenBao, the log store and the SMTP server's port. It reaches the internet only
  through a proxy in `ehos-system`, Squid, that admits GitHub's token host and nothing else over
  HTTPS, so neither another namespace's pods, the node nor the cloud's metadata service is reached
  from it (D-125, #582). An installation whose governance database is outside the cluster loses it
  on upgrade unless it names it in `governance.egress.extraRules`, and one whose SMTP server is on
  a private address loses mail unless it gives it in `governance.egress.smtp.cidrs`; there, a server
  with fixed public addresses can narrow the SMTP port to them.

## [0.12.0] - 2026-10-19

### Changed

- A button that removes something for good is in the error colour: removing an environment or a
  template, deleting a secret or a template default, no longer trusting a repository, and removing
  a GitHub account or refusing one claimed, which now asks first.
- Each console page's description says what the page is for and what is done there, and links
  to its part of EHOS's documentation on GitHub, at the tag of the version that runs, or for a
  build between releases at the commit it was built from.
- EHOS's own logs are called **Logs** in the console, and come after **Audit** in its menu.
- **Templates**, **Environments**, **People**, **Applications**, **Bindings**, an application's
  **deployments from CI** and **My roles**' agents are lists, each with a button (**New
  template**, **New environment**, **Invite someone**, **Upload a manifest**, **Bind a role**,
  **Trust a repository**, **New agent**) that opens its form in place of the list, and back once
  it is done. An application's secret and template default, an environment's default resource
  and an application's resource there, and a resource's class are set the same way, from **Set a
  secret**, **Set a default**, **Change the default**, **Give an application a resource** and
  **Set its class**, instead of in a form under their list or in a table's row. A template's quota,
  limits and resources are changed on its own page, from **Edit** in its row, instead of in a
  section that opened inside the table and pushed the row's actions out of it.

### Fixed

- **Promote to <environment>** no longer breaks over two lines in its candidate's row.
- A promotion's review breaks the digest **In force now** as it does its manifest's, instead of
  running past the panel.
- The **Read** and **Follow** buttons on a logs page, **Extend** on an ephemeral environment's
  page and **Refuse** on a promotion's review sit level with the fields beside them instead of
  below them.
- Coming back to an application's **Versions** from one of its environments showed its tables
  empty until the page was loaded again.
- Removing an ephemeral environment stops a binding's grants Jobs still running before anything
  else, so they hold no CPU the reclaim Job needs on a full node; what the removal waits for is
  written to its `EhosDeployment` as a `Removed` condition, seen with `kubectl describe`, besides
  the operator's log; a step that waits on the workload's Deployment or a Job is taken once it has
  moved, rather than at the next periodic pass; and in an environment only the operator and its
  workloads' controllers may mark a pod `app.kubernetes.io/component=workload` or unmark it (#652).

### Security

- **Breaking:** another application's ephemeral environment is no environment of this one's
  wherever it is named, as it is where environments are listed (D-98, #654): a role binding for an
  application there is refused, by name as a name that is none and by id `not_its_environment`
  (409), and the upgrade removes any made before, each recorded as EHOS's own
  `role_binding.unbind`; binding the application's resource there is `not_its_environment` (409);
  its secrets, its deployment history, its logs, its sign-in and its people agreements there are
  `not_found`, as for a name that is none, where setting a secret there was 409
  `not_its_environment`.
- Each PostgreSQL instance's pods reach only their own instance's: `trial`, where candidates'
  databases live, no longer reaches `shared`'s on 5432 or 8000 (D-108, #523). An upgrade narrows
  the earlier namespace-wide rule, `ehos-data-same-namespace`, in place. An instance removed from
  `dataResources.postgres` before this release, or made by hand in the data namespace, gets no
  rule of its own, so its replicas no longer reach each other: give it one like
  `ehos-data-same-instance-<name>`.

## [0.11.0] - 2026-10-19

### Changed

- **Breaking:** a server on Oracle has a reserved public address, which `up --replace` and
  another availability domain keep and only `down` releases, as AWS's Elastic IP and GCP's static
  address already were. A server made by an earlier release moves to it on its next `ehosctl
  server up` with this release's modules. That gives it a new address once, in place, without
  making the server again. Whatever admits the old address must be told the new one, and the
  console's host given again with `ehosctl install --host` (D-124).
- A workload is given `POOL_SIZE`, sized to its database role's connection limit: half the
  runtime role's less two for the serving container (8 with the default 20), so that two copies fit
  while a rollout runs, and the owner's less two for the migration and the seed (3 with the default
  5). Before, a Phoenix application's default pool of 10, with Oban's notifier, made the new copy
  fail part of its connections with `too_many_connections` until the old one stopped. An
  application that declares a secret `pool_size` gives its serving container that instead. The
  upgrade restarts every workload with a database, and so does a later change of either connection
  limit that changes the pool it gives (D-120, #648).
- The emails EHOS sends, an invitation, a sign-in link and a link that confirms a new address,
  look like the console: the installation's name in the subject and the header, the
  EmpoweredHouse colours and type on a light background, a button with the link written out under
  it, and a notice that the link works once, for how long, and must not be forwarded. An
  invitation names who sent it. Each message also has a plain-text part with the same words and
  link, and loads nothing from elsewhere when it is opened (D-122, #663).
- **Promotions** and `GET /api/v1/promotions` list a promotion that puts another authority in force
  there, an application's first among them, as waiting only for someone who may also register it
  there (`ehos.application.register`), since approving it needs both (D-119). A new platform role,
  `ehos.registrar`, holds that capability alone, and the installation guide says to bind it to the
  process owner as well (#650).
- **Breaking:** asking for a promotion no longer withdraws, without a word, a request someone else
  made for the same application and production environment. `POST
  /api/v1/applications/:name/promotions` refuses it as `already_requested` (409), naming the one
  waiting as `waiting`, unless `"replace"` names that request by its id. The console's candidate
  row links the waiting request's review instead of offering **Promote**, so an approver who may
  also deploy is led to it; asking for another candidate while someone else's request waits shows
  that request and replaces it only when the person says so. The same person asking again for the
  same candidate gets the request already waiting (#649).

- **Breaking:** binding `ehos.process_owner` in an environment that is not production is refused as
  `production_only` (422 in EHOS's API), and the console offers it only at an application, in one
  of its production environments or at the whole platform: a promotion only reaches production, so
  bound anywhere else it approved nothing. A migration removes such bindings made before, each
  recorded as EHOS's own `role_binding.unbind`, naming who made it and `because: production_only`.
  A person whose only such binding it was no longer sees the application's promotions, or those
  waiting, which it opened to them (#554).

### Fixed

- Removing an ephemeral environment whose data is dropped never finished on a node with no CPU to
  spare: the operator started the reclaim Job beside the application, which held the CPU the Job
  waited for. The application now stops first, and the Job starts once none of its pods is left
  (#642).
- An application's page, its logs, `GET /api/v1/applications/:name/versions` and `ehosctl apps
  show` listed other applications' ephemeral environments to anyone bound for the whole
  application or at the whole platform, and the role-binding form offered them as scopes. Each now
  lists the application's own ephemeral environments and the shared ones only, and a review of a
  version in another application's ephemeral environment is refused as not its environment, and
  recorded, as an activation there is (#647).
- `helm uninstall` deleted the governance database, and with it the audit record, every person and
  every role binding. The chart now keeps its CloudNativePG `Cluster` and the network rule that
  confines it, as it keeps the data instances; a reinstall under the same release name takes them
  back and finds the database as it was. Turning `governance.database.cloudnativepg.enabled` off
  on an upgrade keeps it too, with its network rule and password. The chart's README says how to
  delete it on purpose (#584).

### Security

- Setting a secret through EHOS's API is guarded as the console's page is: a crash inside it is
  answered 503 `secrets_unavailable`, and its log names only the error's module or kind and where
  it was, so no crash report carries the value; on the page, a crash in the handler after the
  setting is told on the page, not reported with the form it was sent (#506).
- **Breaking:** a pull request's pipeline credential reaches only that pull request's ephemeral
  environment, `<application>-pr-<number>`, not every preview of its application: another
  environment is `not_found` to it, and it makes no environment of another name
  (`name_not_its_own`). A run of a branch or one started by hand reaches the application's previews
  as before, and a `refs/pull/…` ref that names no number reaches none. A trust that accepts pull
  requests beside an unprotected branch or tag, a way round that pin, now carries the warning
  `branches`, in the console and in the API's `warnings` (D-121, #597).
- Every application's public address answers on HTTPS alone where TLS ends at its Ingress
  (`environments.ingress.tls`, which the installer sets): plain HTTP to it, or to any name under
  `governance.host`, is redirected to HTTPS (301, or 308 for any method but GET), and every answer
  carries HSTS for a year, whatever the application sends. Until now plain HTTP on port 80 reached
  the application, which redirected it and sent HSTS only if it did so itself, as the template's
  `force_ssl` does. The chart gives every Ingress the operator makes Traefik's
  `websecure` entrypoint alone and an HSTS middleware in `ehos-system`, and adds a route on `web`
  that redirects; the operator's admission policy holds the Ingresses to the new annotations. The
  operator re-applies each application's Ingress after the upgrade, in that deployment's next pass
  that gets as far as its addresses; until then its address still answers plain HTTP. A proxy or
  CDN in front that reaches Traefik over plain HTTP while `environments.ingress.tls` is `true` is
  now redirected without end, and must reach it over HTTPS. With an ingress controller other than
  Traefik, set the new `environments.ingress.httpsOnly` to `false`, and have that controller
  redirect and send HSTS itself (#578).
- Approving, requesting, refusing and withdrawing a promotion, deploying, and setting and deleting a
  secret, in the console and through the API, and issuing a credential in the console wait for a
  role binding being removed at the same instant, and are then refused, as sign-in already did; a
  credential also waits for its holder being disabled. Setting and deleting a secret check the person's capability
  again inside the decision, which they did only before it (#553).
- A deployment rolled by a secret being set keeps the deployer of the one it replaces, and the
  identity a pipeline deployed it through; whoever set the secret is recorded on the setting, and on
  the rotation when their setting made it. A candidate's deployer could approve its promotion with
  four eyes on once someone else had set a secret it uses, which had made them its deployer. An
  application's deployment history now names the original deployer for such a roll (#559).
- **Breaking:** **A pod that writes too much to the server's disk is evicted, alone** (#586). Every
  workload's and grants Job's `/tmp` is at most `environments.tmpSizeLimit` (512Mi by default), and
  each environment's `LimitRange` and `ResourceQuota` bound `ephemeral-storage`: by default every
  container asks for 64Mi and may write at most 1Gi, its logs and `/tmp` included, and an
  environment's pods 20Gi together (an ephemeral environment's take the ceiling's, production's
  quota unless the chart sets its own; a ceiling of an installation's own that names no
  `ephemeral-storage` takes production's for it). The kubelet measures what a pod wrote about once
  a minute and evicts it once it is past its limit; its Deployment then starts another. EHOS's own
  pods, the governance plane, the operator, OpenBao, the unavailable page, the log collector and
  the log store, get an `ephemeral-storage` request and limit too, which also bounds their `/tmp`;
  the chart refuses an OpenBao limit below `secrets.storageSize`, since a snapshot is restored
  through `/tmp`. PostgreSQL's instances are not bounded yet (#623). The upgrade restarts every
  workload, and the operator gives existing environments the new quota and limits within 30
  seconds; limits of a template or an ephemeral environment made before it that name no
  `ephemeral-storage` take the installation's. An installation that sets its own `environments.limits` or
  `environments.ephemeral.limits` must add `ephemeral-storage` to them: the chart refuses the
  upgrade and says which key is missing, rather than leave every new pod refused by its quota.
- **Breaking:** **A workload's migration and seed are no longer given its secrets** (#576). The
  `migrate` and `seed` containers get neither the application's `SECRET_KEY_BASE` nor any secret
  its `ehos.yaml` declares, nor `PHX_SERVER`, and write to a `/tmp` of their own, so a script that
  writes its environment to the logs writes none of them, and nothing they leave in `/tmp` is
  read by the serving container, which gets everything as before. Since the `config/runtime.exs`
  that `phx.new` writes raises at boot without `SECRET_KEY_BASE`, they are given a fixed text in
  its place that is no key, the same in every installation: what a migration or a seed signs or
  encrypts with it anyone can forge or read, and the serving container cannot. An application
  whose configuration reads a declared secret at boot with `System.fetch_env!/1` must read it
  with `System.get_env/1`, or only where it serves: otherwise its migration fails, and the rollout
  the upgrade starts, and every rollout after it, stalls after three minutes
  (`ProgressDeadlineExceeded`) while the pods from before the upgrade keep serving the version they
  run. The upgrade restarts every workload that has a migration or a seed.

## [0.10.0] - 2026-10-17

### Added

- **How long a sign-in to an application lasts is the installation's** (D-113). The chart's
  `governance.signIn.absolute` and `governance.signIn.idle`, in hours or days (`30d`, `14d`, at most
  `366d`, `idle` at most `absolute`), replace D-66's fixed 12 hours from the sign-in at EHOS and 1
  hour unused for every application's pages, which stay the defaults. EHOS enforces them at the
  authorization and token endpoints, and gives every workload `EHOS_SIGN_IN_ABSOLUTE` and
  `EHOS_SIGN_IN_IDLE`, in seconds, so the application's own session ends with EHOS's. Disabling a
  person or removing their last role in the application still ends the sign-in at the next
  renewal. A value the chart refuses stops the install; one the governance plane cannot read stops
  it at start. Changing them restarts every workload, and so does the upgrade to this release, which
  gives every workload the two variables. Before raising them, every application needs
  `eh_os_contract_auth` 0.4.0 or later: an earlier one sends a person whose sign-in is past twelve
  hours between itself and EHOS without end. The console's session and `ehosctl`'s are unchanged.

## [0.9.0] - 2026-10-17

### Added

- **Trusts of GitHub repositories, for deploying from CI.** An application's administrator trusts
  GitHub Actions in a repository, named by GitHub's ids, for the refs it accepts and, if wanted,
  only in some GitHub environments, on protected refs or from one workflow. This is done on the
  application's new **Deployments from CI** page (`/applications/:name/deployment-trusts`) or
  through `/api/v1/applications/:name/deployment-trusts` (`docs/deployment-identity-api.md`).
  Setting and removing a trust need `ehos.role_binding.manage` and `ehos.application.deploy`;
  either lets one see them. Each change is recorded as `deployment_identity.trust` or
  `deployment_identity.untrust`. A trust warns when it accepts pull requests or tags (D-110, #530).
  - **The token exchange.** A GitHub Actions job exchanges its OIDC token at `/oauth/token`
    (RFC 8693, `client_id=github-actions`) for a ten-minute credential of the trust's deployment
    identity, on behalf of the person whose linked GitHub account started the run.
    - **Checked:** the token is verified against GitHub's keys and used once; only `pull_request`,
      `push` and `workflow_dispatch` are accepted; the trust's refs, environments, protection and
      workflow are matched; a run whose actor is no confirmed linked account is refused as
      `actor_unknown`, and a linked person who is disabled or does not hold
      `ehos.application.deploy` as `actor_not_permitted`.
    - **Recorded:** each exchange of a trusted repository, as `deployment_identity.exchange`.
      Refusals that match no trust are counted, one row a minute per reason.
    - **GitHub accounts.** A person claims theirs from one of their own refused runs, and a people
      manager who is not them confirms it, on the new **GitHub accounts** page (`/github-accounts`,
      linked from **My roles**) or through `/api/v1/me/github-accounts` and
      `/api/v1/github-accounts`. Recorded as `github_account.claim`, `.confirm` and `.remove`.
    - **What the credential may call:** making, extending, removing and reading an ephemeral
      environment of its application, previewing and deploying there, following its deployments,
      and `GET /api/v1`. Every other route answers 403, recorded with the identity and the person.
      Production, another application and every capability but deploying are refused by
      `Ehos.Authority` too. Each call is checked: a trust removed, the person disabled or
      unlinked, or their deploy binding gone refuses it at once (401 `revoked`). A deployment it
      makes is the person's (`deployed_by`), through the identity (`deployed_through`), so four
      eyes keeps that person from approving its promotion.
    - **`POST /api/v1/deployments` and `/deployments/preview` are now limited** to 600 calls a
      minute per principal, as the other routes are.

- **Promotion to production.** A candidate is a deployment that is active in an ephemeral
  environment of its application. It is promoted to a production environment through
  `/api/v1/applications/:name/promotions` and `/api/v1/promotions/:id/approve`, `/refuse` and
  `/withdraw` (`docs/promotions-api.md`).
  - **The approval decides production's deployment** from the candidate's image and manifest,
    against production's own names, bindings and secrets.
  - **A new role, `ehos.process_owner`,** holds `ehos.release.approve` and approves.
  - **Four eyes.** Neither the candidate's deployer nor the requester may approve, unless the
    chart's new `governance.promotion.fourEyes` is `false`. Every approval records whether it was a
    self-approval.
  - **Recorded** as `promotion.request`, `promotion.approve`, `promotion.refuse` and
    `promotion.withdraw` (D-105, #515).
  - **In the console**, an application's page links to its candidates and promotions
    (`/applications/:name/promotions`). There a candidate is promoted, and a promotion reviewed:
    what its approval binds to, what production would refuse, and what was not verified. It is
    then approved, refused with a reason, or withdrawn. A process owner finds what waits for them
    under **Promotions** (`/promotions`).

- An application's secrets: the credentials it needs, such as a mail server's password, set in
  each environment, or as a template's default for its ephemeral environments, on its page's
  environment tab and through `/api/v1/applications/:name/environments/:environment/secrets` and
  `/api/v1/applications/:name/templates/:template/secrets` (`docs/secrets-api.md`). Each setting
  is a new version, kept in OpenBao; nobody reads a value back, an administrator included: a list
  shows each name, its version, and who set it when. Setting and deleting need the new capability
  `ehos.secret.manage`, which `ehos.administrator` and `ehos.application_administrator` hold and
  the platform's operator does not; a deployer sees the list. A secret a deployment resolves to is
  not deleted (`in_use`), and an environment is removed only once its secrets are, an ephemeral
  one taking them with it. Recorded as `secret.set` and `secret.delete`, never with a value
  (D-99, D-103, #503).

- `ehos.yaml/v4`'s `needs.secrets`: an application names the secrets its workload is given, each
  as an environment variable named after it in upper case (`smtp_password` becomes
  `SMTP_PASSWORD`), with a `version` to pin one. A deployment resolves each to the environment's
  value, then, in an ephemeral environment, its template's default, and is refused,
  `secret_unresolved`, while one has none, or `secrets_unavailable` while OpenBao does not answer.
  The operator reads the versions from OpenBao into one immutable Secret in the environment. Setting
  a secret rolls each deployment whose secrets now resolve otherwise, one given it without a pin or
  given its template's default where the environment's own value is first set, recorded as
  `deployment.rotate`. An application's page shows each template's defaults to whoever manages
  its secrets (D-99, #503).

- `ehos.yaml/v4` and `ehos.manifest/v4`: an application may name `needs.database.seed`, a command
  that fills its schema with data to try it on. EHOS runs it in an ephemeral environment only, never
  in production, whatever the manifest says: after the migration, from the application's image, as
  the schema's owner, with `EHOS_SEED_PROFILE` set to the seed profile of the environment's
  template. It runs at every start, so it must be idempotent. An `ehos.manifest/v2` or `v3` naming
  `ehos.yaml/v4` is refused. The operator refuses a deployment that asks to be seeded where its
  environment is not ephemeral (`SeedRefused`) (D-98, #468).
- An ephemeral environment keeps the seed profile its template named when it was made, shown as
  `seed_profile` in `/api/v1/environments`; a later change to the template seeds it no differently
  (D-98, #468).
- **Dropping a leaked signing key at once.** The chart's README says how to replace the key that
  signs every credential without keeping the old one published, and what is refused afterwards
  (D-33, D-104, #551).

### Changed

- **Breaking:** a deployment straight to a production environment is refused,
  `promotion_required`, through the console, `/api/v1/deployments` and `ehosctl deploy` alike, the
  first deployment included. Production is reached only by promoting a candidate (D-105, #515).
  - The deploy page offers no production environment.
  - D-53's interim is over.
- **A second PostgreSQL instance, `trial`, in the chart's defaults** (D-108).
  - It is for non-production environments, so a candidate with a database has somewhere to run.
  - Its requests are 50m and 128 Mi, with a limit of 256 Mi; an installation that needs none
    removes it from `dataResources.postgres`.
  - **An upgraded installation** gets it unclassified. Classify it *non-production* and choose it
    as a template's postgres before promoting an application with a database
    (`docs/INSTALLING.md`, step 5).

- An `EhosEnvironment`'s `spec.type` cannot change once it is written: the API server refuses an
  object that moves from production to ephemeral or back, since the operator seeds and drops data
  only where an environment says it is ephemeral (D-98, #468).

### Fixed

- An application's deployment history (its page, and
  `/api/v1/applications/:name/environments/:environment/deployments`) could list a deployment
  refused just after another one as if it came first: the two times came from two clocks. Both now
  come from the database's (#413).

## [0.8.0] - 2026-10-15

### Added

- `ehos.log_reader`, a role that reads an application's logs and nothing else, bound for the
  whole platform, one application or one application in one environment. `ehos.telemetry.read`
  says what an application's logs may hold: its users' data and a crashed process's state (D-102,
  #489).
- Ephemeral environments belong to an application (D-98). Whoever holds `ehos.application.deploy`
  on it makes one from a template, which gives it its default bindings, and extends it, in the
  console, through `POST /api/v1/environments` with `type: ephemeral` and `application`, and
  `POST /api/v1/environments/:name/extend` (`environment.extend`). One lives 24 hours unless asked
  otherwise and at most 7 days at once, and an installation has at most 3 for one application and 6
  in all; the chart's `environments.ephemeral` sets each. Only its application is deployed or put
  in force there (`not_its_environment`) (#468).
- An ephemeral environment is taken down whole when it is removed, or within a minute of its expiry
  (`environment.expire`, made by EHOS itself): its deployments are `withdrawn`, a new state, what
  names it is deleted, and the operator drops its schema, its roles and their passwords. A
  production environment's data is never dropped. Its name comes back once every deployment that
  named it is gone (D-100, #468).
- An ephemeral environment gets a quota of its own, smaller than production's: by default
  `requests.cpu` 500m, `requests.memory` 1Gi, `limits.memory` 2Gi and 6 pods, with container
  limits to match (the chart's `environments.ephemeral.quota` and `.limits`). A template may name
  its own quota, merged over that key by key, and its own limits, in the console and as `quota` and
  `limits` in `/api/v1/environment-templates`; each is held to `environments.ephemeral.ceiling`, by
  default production's quota, and refused above it. An environment keeps what it got when it was
  made, shown as `quota` and `limits` in `/api/v1/environments`; one from a template above a
  ceiling lowered since is refused `template_above_ceiling` (D-98, #468).
- Templates for ephemeral environments: the Templates page, `/api/v1/environment-templates` and
  their audit actions (`environment_template.*`). Whoever holds `ehos.environment.manage` names, for
  each kind of need, the resource an environment made from a template binds by default, which must
  serve non-production, and the seed profile its applications are seeded with; one template may be
  the installation's default. Environments are not made from them yet (D-98, #468).
- The chart runs OpenBao 2.7.1 in `ehos-system` (`ehos-openbao`), which will keep the values of the
  secrets people supply: one node, its data on a 1 GiB volume and its seal key in the Secret
  `ehos-openbao-seal`, both kept on uninstall. It unseals and configures itself, and no person holds
  a token for it. Only the governance plane, which may write values and never read them, and the
  operator, which may only read them, reach it. `secrets.enabled: false` turns it off. Back up its
  snapshots and its key apart, as `docs/INSTALLING.md` says (#469).
- Every workload EHOS deploys is given the log collector's address
  (`OTEL_EXPORTER_OTLP_ENDPOINT`, OTLP/HTTP), and its environment's network rules let it reach the
  collector and nothing else in `ehos-system`; metrics, and traces unless a destination is bound,
  are not exported. Its pods carry the image they run (`ehos.empowered.house/image`), and every
  line and span they send is attributed to their application, environment and image from the pod,
  whatever the workload claims. In an environment, only the operator, and the controllers that make
  its workloads' pods, may set or change those labels on a pod or a pod's template. Upgrading
  restarts every application once, for the new variables and label (#454).
- An application's logs in an environment are read through EHOS's API,
  `GET /api/v1/applications/:name/environments/:environment/logs`, and EHOS's own through
  `GET /api/v1/platform/logs`, newest first and a page at a time, narrowed to a deployment, a time
  or a text; without a time, the last hour. Reading needs the new capability
  `ehos.telemetry.read` there, held by `ehos.application_administrator` and `ehos.log_reader`;
  EHOS's own need `ehos.platform_telemetry.read` at the whole platform, held by
  `ehos.platform_operator`, which reads no application's (D-102, #489). Every reading is in the
  audit record as `telemetry.read`, without its lines; a store that does not answer is
  `503 logs_unavailable` (#464).
- The console reads the same logs: an application's in each environment where one may read them,
  from its environment's tab, and EHOS's own under "EHOS logs" for whoever reads them at the whole
  platform. Lines come newest first, narrowed to a time, a text or a deployment, with "Older" for
  the page before; "Follow" adds new lines at the top as they come, for at most an hour, and stops
  within fifteen seconds of the reader losing the binding. One person follows at most three logs
  at once (D-97, #464).
- The API follows the same logs as they come: `…/logs/tail` and `/api/v1/platform/logs/tail`
  answer server-sent events, a line each with its time as the event's id, a heartbeat every
  fifteen seconds, and an `end` event saying why the tail stopped. A tail ends with the
  credential that opened it (`credential_expired`), and `Last-Event-ID` resumes after the last
  line had, at most five minutes back; a fourth tail at once is `429 too_many_tails` (D-97, #464).

### Changed

- **Breaking:** an ephemeral environment made before this release gets the chart's smaller
  ephemeral quota and limits, rather than production's, when the operator next passes over it:
  `requests.cpu` 500m rather than 2, `requests.memory` 1Gi rather than 4Gi, `limits.memory` 2Gi
  rather than 8Gi, 6 pods rather than 20, and at most 1Gi of memory for a container rather than
  2Gi. What runs keeps running; a new pod beyond them, a rollout's second copy included, is refused
  until the environment is removed or `environments.ephemeral.quota` and `.limits` are raised
  (D-98, #468).
- **Breaking:** removing an environment needs its name typed: a field in the console, `confirm` in
  `DELETE /api/v1/environments/:name` (`confirmation_required` otherwise), and a production
  environment is removed only by whoever holds the new `ehos.environment.remove_production`, which
  only `ehos.administrator` holds; `ehos.environment.manage` no longer removes one. An environment
  with a deployment that may be in force is refused removal (`in_use`), as D-58 says (D-100, #468).
- **Breaking:** `POST /api/v1/environments` with `type: ephemeral` needs the `application` it
  belongs to (D-98, #468).
- Inviting a person again ends every sign-in link they were given before, so a link someone else
  may have seen, and nobody has used, is taken away (#446). The console and `ehosctl server invite`
  give a new link in its place; `ehosctl people invite` gives none, and the person then needs one
  from either.

### Fixed

- A JSON log line, an application's or EHOS's own, shows its level in the console and in
  `ehosctl logs`: EHOS's log collector takes its `log.level`, or else its `level`, as its severity
  when the line has none, where every line read from a pod had read as unspecified. A plain-text
  line, or a level written as a number, still has none (#485).
- A rate limit's minute starts at a caller's first call rather than on the clock's minute, so calls
  made close together are always counted together (#418).

### Security

- The data instances in `ehos-data` reach the Kubernetes API server's own addresses alone, read
  from the cluster at install or upgrade, as the log collector and OpenBao do; any address on 6443
  before. `dataResources.apiServer` applies only to a render without the cluster (#451).
- EHOS's log collector drops credentials and the names it sets itself from an instrumentation
  scope's attributes, as it does from a line's, a span's and a resource's (#463).
- EHOS serves HTTP/1.1 alone, on its endpoint and on its probes' listener: Bandit's HTTP/2 stack,
  which a pod inside the cluster could reach without TLS, is off. A trickle of WINDOW_UPDATE
  frames could pin its stream processes (EEF-CVE-2026-105659), for which Bandit has no fixed
  release yet.
- EHOS's log collector drops a request's query string, `url.query`, `url.full`, `http.target` and
  `http.url` in any case, nested or in a list, from every span and line before keeping or sending it
  on, as it drops attributes named like a credential. A sign-in callback's `code` and `state`, a
  CSRF token or a link's token carried there would otherwise reach a trace's external destination.
  Only these names are caught: a URL under another key, or in a line's text or a stack trace, is
  not (#485).

## [0.7.1] - 2026-10-13

The first release of 0.7: the tag `v0.7.0` was pushed on a commit that was not its release, and
published nothing. A tag is never moved or removed, so the release is 0.7.1.

### Added

- `mix ehos.cluster up --from-release newest|VERSION` installs that EHOS release into a new local
  cluster, from GHCR by digest, before the checkout's build, which then upgrades it; CI's Cluster
  job runs it, so every pull request runs its migrations over the last release's data
  ([D-92](docs/adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md),
  #422).
- The chart installs a log collector on every node and VictoriaLogs, which keep what EHOS's own
  workloads and the applications it deploys write to standard output, for seven days, each line
  attributed to its application and environment from the pod that wrote it. The `telemetry.*`
  values set the retention, how full the disk may get before the oldest days go, and an external
  OTLP destination ([D-93](docs/adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md),
  [D-94](docs/adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), #428).
  A restarted collector carries on where it stopped, with its offsets on the node under
  `/var/lib/ehos`; it reaches only DNS, the Kubernetes API (`dataResources.apiServer`), the store
  and its destination. The API server's own address is read from the cluster when the chart is
  applied; a render without the cluster gives it `dataResources.apiServer` (#430, #431,
  [D-96](docs/adr/0096-the-log-collector-keeps-its-read-offsets-in-a-directory-on-the-node-handed-to-it-by-a-step-that-may-only-chown.md)).
  Traces are not received yet: no workload can reach the collector's OTLP port. When they are, a
  span's events are redacted as the span is before they reach a destination (#433).

### Changed

- The console reads more easily. A row of the audit record, and of My activity, opens on a click
  to its details, as indented JSON coloured by kind, in place of a narrow column of raw JSON, and
  its time reads `2026-10-13 09:01:01 UTC`, the full timestamp in its title. A role lists its
  capabilities with their labels, kinds and names each in a column; what the platform's and the
  applications' roles grant opens in a panel with a chevron. Every table with no rows says so in
  the table, and Installation holds its tables' places with placeholder rows until the cluster is
  read. An environment's resources say what each part is for: the default resource an
  application is first deployed on, and the resource each application keeps, so its data does
  not move when the default changes. Forms that sit beside a table's row, or below it, line up
  (#449).
- **Breaking:** `mix ehos.server.check --version V [--upgrade-to W]` checks a released EHOS with the
  released `ehosctl` eh-os pins, as an operator installs it, and can upgrade it to a later release
  and be refused the way back; it takes no `--digest`, and the Server check workflow takes a
  `version` and an `upgrade_to`
  ([D-95](docs/adr/0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md),
  #429).
- `mix ehos.cluster deploy` stops when the cluster cannot say whether it holds the pull credential,
  rather than leaving environments without it
  ([ehos-tools#174](https://github.com/EmpoweredHouse/ehos-tools/issues/174)).

### Removed

- **Breaking:** `mix ehos.server` and `mix ehos.install`. A server is made and EHOS installed and
  upgraded with `ehosctl server`, `ehosctl install` and `ehosctl upgrade`, by version, with no
  checkout of eh-os (`docs/INSTALLING.md`, #429). They need `ehosctl` 0.6.0 or later; `ehosctl
  upgrade` finds an EHOS that `mix ehos.install` put there by its image's digest.

### Security

- Upgrading from 0.6.0 installs the log collector and its store unless `telemetry.enabled` is
  `false`. The collector runs on every node, tainted ones included; it reads every pod's log files
  under `/var/log/pods` before it keeps EHOS's and the applications', may get, list and watch
  every pod and namespace, and keeps its offsets in a directory on the node, handed to it by a step
  that runs as root with `CAP_CHOWN` alone (D-96). The store keeps what workloads write to
  standard output, which can hold personal data, for seven days on a 10Gi volume of the cluster's
  default storage class; the volume and its password are kept when the chart is removed. Their
  images come from Docker Hub, pinned by digest: a cluster that cannot pull from `docker.io`
  needs a mirror before upgrading.

## [0.6.0] - 2026-10-12

### Added

- EHOS's API reads an application's deployments in an environment, as its page's tab shows them:
  the one in force with its state and addresses, and those before it with why each failed or was
  refused, at most `limit` of each
  (`GET /api/v1/applications/:name/environments/:environment/deployments`,
  `docs/deployments-api.md`, #413). A refused read is recorded as `deployment.read`.

### Changed

- The code that installs EHOS, into the local cluster or onto a server, is the package
  `ehos_platform` from ehos-tools, which `ehosctl` will share
  ([D-92](docs/adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md),
  #404). `mix ehos.cluster`, `mix ehos.install` and `mix ehos.server` work as before.
- `mix ehos.cluster up` and `mix ehos.install` leave CloudNativePG, cert-manager and trust-manager
  as they are when each is already installed at its pinned version, and only wait for them, and
  CloudNativePG's chart is pulled by its digest, as the other two are (#220).

### Fixed

- `mix ehos.server tunnel` no longer hangs on a tunnel's SSH master that does not answer: each
  control command gives up after five seconds and no longer reads `~/.ssh/config`. A master of
  its own that does not answer is named, to be stopped, rather than left holding the port beside
  a second one (#291).
- Whenever `ehosctl login` asks someone already signed in to type their password, after a sign-in
  link or with the console open, the log-in page says that being signed in does not count for the
  terminal, and offers to cancel the terminal's sign-in and go to the console; before, a sign-in
  link sent them back to the log-in page without a word, and every later log-in did the same
  (#410).

## [0.5.0] - 2026-10-12

### Added

- `ehosctl` signs a person in as a public client of EHOS's provider
  ([D-89](docs/adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md),
  Stage 7, #319):
  - the client `ehosctl` is built in: it proves itself with nothing but PKCE, and returns to
    `http://127.0.0.1:<port>/callback` or `http://[::1]:<port>/callback`, any port;
  - a code is given only for a sign-in at EHOS of the last five minutes, to any person not
    disabled, and names no session at EHOS, so signing the browser out does not end it;
  - each credential, for EHOS's API (no `resource`, or EHOS's issuer) or for an application ×
    environment where a role is bound to the person (its address), is a renewal decided and
    recorded as the Credentials page's;
  - the terminal's sign-in lives seven days, and a refresh token three days unused;
  - `POST /oauth/revoke` (RFC 7009) ends a terminal's sign-in, recorded as `sign_in.revoke`;
    discovery lists `none` and the revocation endpoint, and the chart routes the endpoint to its
    page for when EHOS is unavailable.
- The console lists a person's signed-in terminals in their settings, with when each was made,
  last used and ends, and signs any of them out; a people manager signs out every terminal of a
  person from the people page. Each is recorded as `sign_in.revoke` (D-89).
- EHOS's API reads and manages environments and resources, as their console pages do
  (`docs/environments-api.md`, #337), and tells a person's terminal their roles and applications
  (`docs/terminal-api.md`, #328). These routes refuse with
  `{"error": "<code>", "message": "<sentence>"}`, in `docs/refusals.md`'s words, as the people's
  routes and a deployment do.
- EHOS's API binds and unbinds roles (`docs/role-bindings-api.md`), and lists an application's
  versions, reviews one and activates it in an environment (`docs/versions-api.md`), as the
  Bindings and application pages do, through the same checks and audit record (#340). An
  activation names the version it expects to replace, and is refused if another is in force by
  then. A refused read of either is recorded, as `role_binding.read` or `manifest.read`.

- EHOS's API reads the audit record, in pages, inside the scopes where `ehos.audit.read` is held,
  and a person's own activity, and lists and creates a person's agents (`docs/audit-api.md`,
  `docs/terminal-api.md`, #343), as the Audit, My activity and My roles pages do. A refused read of
  the record is recorded as `audit.read`.
- EHOS's API lists a person's terminals and signs any of them out, and signs every terminal of
  another person out for a people manager, as the settings and the people page do
  (`docs/terminal-api.md`, `docs/people-api.md`, P-4, #375). Each is recorded as
  `sign_in.revoke` with `how: "terminals"`, which the console's now say too, in place of
  `"console"`: the record's `via` says which surface asked.
- A person has at most 200 agents, on My roles and through the API alike: one more is refused,
  `too_many_agents`, and recorded (#344).
- The console's Installation page and `GET /api/installation` show where the installation runs
  and what it uses: its name, provider, region and size, each node's capacity and current CPU and
  memory, and each environment's quota and use and its applications' (`docs/installation-api.md`,
  [D-90](docs/adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md),
  #349). It is read by a holder of a platform capability; anyone else is refused and recorded as
  `installation.read`. The chart takes an `installation` value, which `mix ehos.install` and
  `mix ehos.cluster` fill, and gives the governance plane a `ClusterRole` that lists nodes, quotas
  and the metrics API and nothing else.
- Each release tag `vX.Y.Z` publishes a GitHub release whose notes are this file's section for it,
  with a `release.json` that names the image index by digest and says what that EHOS produces,
  accepts and requires (`docs/releases.md`,
  [D-91](docs/adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md),
  #358).
- A release also carries what installs it: the chart, at
  `oci://ghcr.io/empoweredhouse/charts/ehos` under the release's version, and the OpenTofu modules
  with the cloud-init template, as the asset `ehos-modules.tar.gz`. Its `release.json` names the
  chart by digest and the archive by SHA-256, and says with `migrates` whether the release changes
  the governance database since the previous one (`docs/releases.md`,
  [D-92](docs/adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md),
  #392).
- EHOS's image carries the commit it was built from, as `EHOS_COMMIT` (D-91). `mix ehos.cluster
  deploy` gives it too, when the checkout has no changes, so a local cluster's `GET /api/v1` says
  which commit it runs (#366).
- `POST /api/v1/deployments/preview` answers what deploying a manifest to an environment would do,
  as the deploy page shows it before it is confirmed, and writes nothing; it is refused and recorded
  as the page is (`docs/manifest.md`, P-4, #373).
- EHOS's API lists, agrees to and withdraws the console's two agreements: another application's
  pages getting credentials for an application (D-70), and an application reading the people
  (D-81), recorded and refused as the console records and refuses them
  (`docs/agreements-api.md`, P-4, #374).
- `GET /api/v1` says what this EHOS is and what it works with, to any credential for its API: its
  version and commit, the interfaces it produces (`ehos.api/v1`, `ehos.credential/v1`) and accepts
  (every `ehos.yaml` and manifest version), the oldest `ehosctl` it serves, and the routes of
  `/api/v1` (`docs/releases.md`, D-91).

### Changed

- **Breaking:** the refusals of `/api/people` and `POST /api/deployments`, and the 413 of a body
  over the limit, answer `{"error": "<code>", "message": "<sentence>"}` with `docs/refusals.md`'s
  codes, in place of their earlier shapes (#335).
- **Breaking:** a manifest submission's 403 and 422 answer
  `{"error": "<code>", "message": "<sentence>"}`, with the reasons in `reasons` instead of
  `errors.reasons` (#340).
- EHOS's API is `ehos.api/v1`, at `/api/v1/…`, and its documents name those paths (D-91).
- Between releases, EHOS's version is the next release's with `-dev`, in `mix.exs` and the chart
  alike (D-91).
- Sign-in's pruner deletes expired rows in batches of a thousand, one statement each, so a backlog
  left by a pruner disabled for long, or a database away for days, shrinks instead of timing out
  on every pass. It also prunes used client assertions, which each token request deleted before;
  a token request no longer deletes anything, so `sign_in_client_assertions`, like the other three
  tables, grows while no node's pruner runs (#162).
- A terminal refused a credential for an application in an environment where no role is bound to
  the person is recorded as the console records the same refusal: `credential.issue`,
  `no_capability`, in that application and environment, with the roles considered. It was
  `invalid_target`, platform-wide. `POST /oauth/token` still answers `invalid_target`, which
  stays for an address that is no application's (P-4, #376).

### Deprecated

- The API's routes at `/api/…`. They answer as their `/api/v1/…` ones through 0.5, and 0.6
  removes them: an application reading the people calls `GET /api/v1/people` (D-91).

### Removed

- `mix ehos.invite`, `mix ehos.environment.create` and `mix ehos.environment.write_objects`
  (D-87, #337). People are invited and environments created in the console or with `ehosctl`; the
  first administrator from source is `mix run -e 'Ehos.Release.invite("you@example.com")'`, as a
  release's is `bin/ehos eval`, and writing the objects of environments from before 0.3.0 is
  `Ehos.Release.write_environment_objects()`, either way.

### Fixed

- Sign-in's token endpoint and userinfo answer a body too large (413), one the parsers cannot
  decode, and text EHOS cannot store (400) in OAuth's JSON, `"error": "invalid_request"` with
  `error_description`, uncached, and at userinfo with `WWW-Authenticate` (RFC 6750 §3.1), whatever
  the client accepts; they were refused before the router, as the console's HTML or Phoenix's
  `errors.detail`. So does the new revocation endpoint. The authorization and end-session
  endpoints skip an empty pair, `a=1&&b=2`, as Plug and the token endpoint's form do, where they
  refused it as a parameter sent twice ([#168](https://github.com/EmpoweredHouse/eh-os/issues/168)).
- Pages that call another application get its credential once that application's side agreed:
  a sign-in's granted set is the client's own application and every application it may get
  credentials for, whether or not the authorization request names them
  ([D-88](docs/adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md)).
  `eh_os_contract_auth` names none, so every such request was refused `invalid_target`. Found by
  Stage 9's closing test (#198).

## [0.4.0] - 2026-10-09

### Added

- The people directory (Stage 11,
  [D-80](docs/adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md),
  [D-81](docs/adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md),
  [D-82](docs/adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)):
  - A person has an optional name, given at invitation, changed by a people manager or by
    themselves, each change recorded as `person.rename`. `ehos.people.read`, which
    `ehos.people.manage` implies, and the role `ehos.people_reader`, bound only at the platform,
    let someone see the people, without the disabled and without any action.
  - EHOS's API lists people (`GET /api/people`, with `state`, a prefix `q` and pages through
    `Link`) and reads one (`GET /api/people/:id`), and lets a people manager invite, rename,
    disable and enable them, never answering a sign-in link; 600 calls a minute per principal on
    each node (Hammer). `docs/people-api.md` describes the calls.
  - Sign-in offers the scopes `email` and `profile`: the ID token and userinfo carry `email`,
    `email_verified` and `name` for the scopes granted, read from the person at the time; the
    credential carries the granted scopes as `scope`, which grants nothing; a renewal may ask for
    fewer. Userinfo answers only for the client's own application.
  - The console shows Environments and Resources only to whoever holds a platform capability
    (register, deploy, release approve, environment manage, resource manage) at any scope. My
    roles links each of the person's own application roles to the application's pages, and **My
    activity** shows what was done in their name or their agents', in pages.
  - `ehos.yaml/v3`: v2 and `needs.people: read`, its only value; v1 and v2 convert to it
    unchanged but for `schema`. `ehos.manifest/v3` is v2 whose `ehos_yaml` may also be
    `ehos.yaml/v3`; `ehos.manifest/v2` keeps taking only v1 and v2. `needs.people` is in the
    manifest's digest, not its authority form. The console's **Check ehos.yaml** page shows it.
  - A deployment of a manifest whose `needs` has `people: read` writes `spec.people`; the
    operator gives the workload a client key and `EHOS_CLIENT_ID` and `EHOS_CLIENT_KEY_FILE`, with
    or without `signIn`, and `EHOS_SIGN_IN_APPLICATIONS` only with it. The deploy preview says
    when a deployment adds the request, which the authority digest does not show.
- `ehos.yaml/v2` ([D-51](docs/adr/0051-ehos-yaml-is-defined-by-ehos.md),
  [D-69](docs/adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)):
  v1 and the key `sign_in`, whose presence makes the workload a client of sign-in through EHOS.
  `sign_in: {}` asks for its own application only, and `sign_in.applications` names the others,
  each once and never its own; `sign_in` without a public entry `web` is refused. EHOS serves the
  schema at `/schemas/ehos.yaml/v2.json`, reads v1 and v2 into one model, and converts a v1 file
  to v2 unchanged but for `schema`: a v1 file signs nobody in.
  - `ehos.manifest/v2` carries `sign_in` when its `ehos_yaml` is `ehos.yaml/v2`. `sign_in: {}` is
    kept in the canonical form, so it is a new version, and `sign_in.applications` is sorted; it
    is not in the authority form.
  - A deployment of a manifest that declares `sign_in` writes `spec.signIn`, which the operator
    gives a client key for.
  - The console's **Check ehos.yaml** page says whether a file's pages sign people in.
- Sign-in serves its first clients: a release derives them from the deployments EHOS made
  (`Ehos.SignIn.Clients.Deployments`), in place of knowing none. `<application>/<environment>` is
  a client while the application's active deployment there signs people in (`spec.signIn`) and
  the operator has reported its key, which the poller keeps in the deployment's row. Its redirect
  URI is `https://<application>.<environment>.<installation domain>/auth/ehos/callback`, its
  post-logout address that host's root, and its own address is its one `resource` until other
  applications agree (Stage 9's step 3).

- The operator gives a workload whose `EhosDeployment` spec has `signIn`, which the governance
  plane writes for a manifest that declares `sign_in`, a client key for sign-in
  ([D-64](docs/adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md),
  [D-68](docs/adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md),
  [D-69](docs/adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)):
  - an Ed25519 key pair, generated once per application × environment and kept across redeploys,
    in the Secret `ehos-sign-in-key-<application>` of the environment's namespace;
  - the private JWK, with `use` `sig`, `alg` `Ed25519` and its RFC 7638 thumbprint as `kid`,
    mounted into the serving container alone at `EHOS_CLIENT_KEY_FILE`, beside `EHOS_CLIENT_ID`;
  - its public half in the `EhosDeployment`'s status as `clientKey`, which the CRD declares; a
    Secret that does not hold such a key is reported as `SignInKeyInvalid` and never replaced.

  The pods carry the key's `kid` as the annotation `ehos.empowered.house/client-key`, so a key made
  again, after its Secret was deleted, rolls them out. The CRD's spec gains `signIn`, refused
  without a public entry `web`; nothing writes it until `ehos.yaml/v2` declares `sign_in`.

- A workload that signs people in is given `EHOS_SIGN_IN_APPLICATIONS`
  ([D-68](docs/adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)):
  a JSON object from each application its `sign_in.applications` names to the address its pages
  send as `resource`, `https://<application>.<environment>.<installation domain>`, sorted by name,
  and `{}` for `sign_in: {}`. Every declared application has one, agreed or not.
- An application's side agrees that another workload's pages may get credentials for it
  ([D-70](docs/adr/0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md)):
  a section **Sign-in** on its environment's tab lists the workloads whose deployments in force
  there ask for it, with **Agree** and **Withdraw** for a holder of `ehos.application.deploy`
  there, each a decision in the audit record (`sign_in.agree`, `sign_in.withdraw`). An agreed
  application its active deployment names is in the client's `resources`; a deployment that names
  one is never held for it, and the deploy preview says which wait. A withdrawal takes effect at
  the next authorization request, code exchange or renewal.
- `mix ehos.conformance` and the CI job **Conformance**
  ([D-66](docs/adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md),
  [D-71](docs/adr/0071-nonce-stays-required-and-the-conformance-gate-expects-the-request-without-nonce-to-fail.md)):
  the OpenID Foundation's conformance suite, `release-v5.3.1`, against a conformance build of
  EHOS, the Basic OP modules with `private_key_jwt` and the Config OP plan; a run fails on any
  failure, warning or skip outside `conformance/expected-*.json`, and on any listed one that does
  not happen.

### Changed

- The bindings page's role picker is `ehos_design` 0.2.0's `picker/1`
  ([D-86](docs/adr/0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md)):
  a role is chosen from the keyboard too, with the arrow keys, Home, End, Enter and Escape, and
  reaches the page as `binding[role_key]` with the form's change. A role the binder may no longer
  bind after a reload is chosen no more.
- The console is styled from the package `ehos_design` 0.1.0, from ehos-tools
  ([D-72](docs/adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)),
  instead of its own copy of the design system, which is deleted. It serves the fonts at
  `/ehos_design/fonts/` in place of `/fonts/`. ehos-tools is private, so `mix deps.get` needs Git
  credentials that may read it, and the image's build a token passed as the build secret
  `github_token`, which `mix ehos.cluster` takes from `GITHUB_TOKEN` or `gh auth token`.

### Fixed

- A keyboard-focused primary button keeps its focus ring while the pointer is over it.
- The governance plane refuses to start with a credentials' issuer that is plain `http` on any
  host but `localhost`, `127.0.0.1` or `::1`, or that carries anything but a scheme, a host and a
  port, which both discovery documents would publish with its `jwks_uri`; the reason is logged.
  The chart refuses `governance.url.scheme: http` on any host but `localhost` or `127.0.0.1`
  ([#118](https://github.com/EmpoweredHouse/eh-os/issues/118)).
- A request carrying `request` or `request_uri` is refused by name, `request_not_supported` or
  `request_uri_not_supported`, before PKCE or `nonce` is asked for, rather than as
  `invalid_request` when it lacks one.
- A renewal at sign-in's token endpoint returns an ID token, as the code exchange does (OpenID
  Connect Core §12.2): the same `iss`, `sub` and `aud`, the sign-in's `auth_time` and `sid`, no
  `nonce`. `oidcc` refuses a refresh response without one, so no session could have renewed
  ([#133](https://github.com/EmpoweredHouse/eh-os/issues/133)).
- Ended sign-in sessions are pruned on a schedule on each governance node, within a minute of its
  start and then every fifteen minutes, and no longer after a code exchange, so
  `sign_in_ended_sessions` does not grow while no client signs in
  ([#129](https://github.com/EmpoweredHouse/eh-os/issues/129)).
- Expired authorization codes and refresh tokens are pruned by the same schedule, and no longer
  on the request after an authorization, a code exchange or a renewal, where a database error
  answered 500 for a code or a token already issued
  ([#138](https://github.com/EmpoweredHouse/eh-os/issues/138)).
- Sign-in's token endpoint refuses a parameter sent more than once (RFC 6749 §3.2) as
  `invalid_request`, and more than one `resource` as `invalid_target`, since a credential has one
  audience; it served the last value sent, which something in front of EHOS may have read
  otherwise. It reads the form body as it was sent, before anything in it is decided
  ([#124](https://github.com/EmpoweredHouse/eh-os/issues/124)):
  - a parameter whose name has brackets, such as `resource[]`, is `invalid_request`;
  - a body is a form only when its media type is `application/x-www-form-urlencoded` itself, not
    one that begins so;
  - a form or JSON body longer than 64 KiB is answered 413;
  - userinfo reads `access_token` from a form body only (RFC 6750 §2.2), no longer from JSON or
    multipart, and refuses one sent twice, a bracketed name or more than one content type as
    `invalid_request`; that refusal, and the one of a token sent both in the header and in the
    body, now carry `error_description` and `WWW-Authenticate` (RFC 6750 §3.1);
  - a form or JSON body to userinfo longer than 64 KiB is answered 413, as the token endpoint's.
- While EHOS is unavailable, the chart answers `/oauth/token` and `/oauth/userinfo` with its JSON
  page rather than the console's HTML one, and that JSON also carries OAuth's
  `"error": "temporarily_unavailable"` and `error_description` beside `errors.detail`
  ([#127](https://github.com/EmpoweredHouse/eh-os/issues/127)).

## [0.3.0] - 2026-10-02

Stage 5, the first deployment ([evidence](docs/evidence/stage-5.md)): EHOS deploys an application
by digest into a production environment it made, gives it a database, an address and a
certificate, reports its status back and undoes what is changed by hand, and the application keeps
serving while EHOS is stopped. It also carries Stage 9's first steps toward signing in to an
application through EHOS, which serve no client yet: a release knows none until Stage 9's step 2.

### Added

- The authorization endpoint of sign-in through EHOS, `GET /oauth/authorize`
  ([D-64](docs/adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md),
  [D-66](docs/adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md)),
  on attesto 2.1.0's protocol core:
  - the code flow only, with PKCE (`S256`), `state` and `nonce` required, the one scope `openid`;
  - a person signed in to the console is signed in to the application; one with no role in any
    application of the request's granted set is refused on EHOS's own page, and recorded;
  - the absolute limit of twelve hours from the sign-in at EHOS, and `max_age`, make the person sign
    in again;
  - the response carries `iss`.

  No release serves a client yet: they come with Stage 9's step 2.
- The token endpoint of sign-in, `POST /oauth/token`, `GET`/`POST /oauth/userinfo`, and OpenID
  Connect discovery at `/.well-known/openid-configuration`, beside `ehos-issuer` and naming the
  same `issuer` and `jwks_uri` (D-64, D-66):
  - clients prove themselves with `private_key_jwt` only, each assertion accepted once;
  - each request returns one EHOS credential, naming the client in `client_id`, for the one
    application its `resource` names in the sign-in's granted set, or for the client's own;
  - the code exchange adds an ID token, signed with Ed25519, without `cap` or `at_hash`, and a
    refresh token rotated on every use, whose reuse revokes the sign-in; it lives an hour unused
    and never past twelve hours from the sign-in;
  - a refused renewal is recorded and keeps the refresh token it presented.
- Signing out through EHOS, `GET /oauth/end_session` (OpenID Connect RP-Initiated Logout), and
  signing out of the console, end every application's sign-in of that browser, revoking their
  refresh tokens and spending their codes. A request with the ID token of the person signed in
  is served at once; any other asks the person to confirm. A return address is honoured only
  when it is exactly the one EHOS derives for the client (D-64).
- The issuer document at `/.well-known/ehos-issuer`, `ehos.issuer/v1`: the issuer, where its keys
  are, the credentials' format and the longest one EHOS issues (`credential_max_lifetime`), for
  applications to bound a credential's lifetime by
  ([D-44](docs/adr/0044-issuer-publishes-credential-metadata.md)). The governance plane does not
  start when the maximum it publishes is shorter than the lifetime it issues.
- `ehos.yaml` has one definition, EHOS's: the JSON Schema `ehos.yaml/v1`, which every installation
  serves at `/schemas/ehos.yaml/v1.json` and every release carries in `priv/schemas/`, explained in
  [docs/ehos-yaml.md](docs/ehos-yaml.md) ([D-51](docs/adr/0051-ehos-yaml-is-defined-by-ehos.md)).
  EHOS refuses a file that is not strict: an unknown or duplicate key, an anchor, an alias, a tag
  or a directive, a key that is not a string, a second document, a number JSON cannot hold, a
  value of the wrong type, a missing `schema`, two endpoints with one name or one port, or an
  endpoint on the health port; and one that only makes its parser work, nested deeper than 16
  levels, with more than 256 of `[` and `{`, or with a list of more than 256 entries, or that its parser has not read within a second. Every reason names the value's path and its line.
- The console's **Check ehos.yaml** page, open to anyone signed in, and
  `POST /api/ehos-yaml/check` check an `ehos.yaml`, or an application manifest, and record
  nothing. For a valid file they show what EHOS reads, defaults applied, and the keys the generator
  adds when it makes the manifest.
- The application manifest `ehos.manifest/v2`, beside v1: an `ehos.yaml` extended with what the
  contracts offer, under `offers`, with `ehos_yaml` naming the version its `needs`, `serves` and
  `health` are read as ([D-52](docs/adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md),
  [docs/manifest.md](docs/manifest.md)). Submissions, the checking page and
  `POST /api/ehos-yaml/check` accept it.
- Every manifest version has an authority digest beside its digest: the digest of what it says
  about authority, the same for a v1 and a v2 that offer the same. A migration computes it for the
  versions already stored and changes no digest. Activating a version whose authority digest is the
  one in force is recorded as changing no one's authority, and the console says so instead of
  listing differences. `POST /api/ehos-yaml/check` returns it as `authority_digest`.
- Environments are real: the operator makes each one's namespace, `ehos-env-<name>`, with Pod
  Security `restricted`, its own `RoleBinding`, a `ResourceQuota`, a `LimitRange` and network rules
  that deny everything but traffic inside the namespace, DNS and the ingress controller's TLS port,
  reports `Ready`, and deletes the namespace before it lets a deleted `EhosEnvironment` go
  ([D-55](docs/adr/0055-operator-realises-environments-and-deployments.md)). The chart's new
  `environments` values set the quota, the limits, where DNS and the ingress controller run, and
  the registries a pod in an environment may pull from, by digest only.
- The console's **Environments** pages: every environment with what the operator reported, and,
  for holders of `ehos.environment.manage`, creating one, a second production one included
  ([D-57](docs/adr/0057-several-production-environments-and-resources-apart.md)), and removing one
  nothing names. Both are recorded, allowed or refused. A removed environment keeps its row for the
  record, and its name is free again once the cluster has removed it
  ([D-58](docs/adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)).
- Admission policies, installed with the operator's roles, confine every write the operator makes
  to the namespaces it made, and admit in an environment only pods whose images are pinned by digest
  from an allowed registry, whoever creates them.
- Data resources ([D-54](docs/adr/0054-resources-bindings-and-a-schema-with-two-roles.md)): the
  chart installs each PostgreSQL instance its new `dataResources.postgres` lists, one called
  `shared` by default, as a CloudNativePG `Cluster` in the namespace `ehos-data`, with no
  superuser, application roles admitted to the database `apps` only and over TLS, and network rules
  that admit only EHOS's environment namespaces on 5432. `bin/migrate` registers each one.
- The console's **Resources** page, open to anyone signed in: every registered resource, with its
  kind and PostgreSQL version. A holder of the new capability `ehos.resource.manage`, which
  administrators and platform operators hold, sets once whether a resource serves production
  environments or non-production ones
  ([D-57](docs/adr/0057-several-production-environments-and-resources-apart.md)).
- Bindings: an environment's default resource for a database, chosen when it is created or on its
  page, and an application's own resource there, which gives it the schema
  `<application>_<environment>` on that resource instead. A binding across the line between
  production and the rest, a schema's name another binding has or longer than 57 characters, and
  moving a binding a deployment has used are refused and recorded. An environment with a resource
  binding cannot be removed until the binding is. A deployment's preview says which resource and
  schema its database would get, or why it would be refused (FM-28).
- The governance database admits, in the cluster, only the governance plane's pods, its own
  instances and CloudNativePG's operator: a NetworkPolicy on its pods refuses every other pod,
  whatever its own namespace's rules ([D-60](docs/adr/0060-ehos-database-apart-and-confined.md)).
  The chart's new `cloudnativepgOperator` says where CloudNativePG's operator runs; it replaces
  `dataResources.cloudnativepg`, and `helm upgrade --reuse-values` from an earlier release fails
  naming it.
- cert-manager and trust-manager are prerequisites of every installation
  ([D-59](docs/adr/0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md)): each data
  resource's server certificate comes from a CA the chart makes in cert-manager's namespace, and
  trust-manager copies that CA's certificate, and EHOS's own from the new
  `environments.caCertificate`, into every environment's namespace as the ConfigMaps
  `ehos-data-ca` and `ehos-ca`. Nobody outside `ehos-data` may be issued a certificate from it.
- The operator provisions a deployment's database from the binding `EhosDeployment` names in its
  new `spec.data` ([D-54](docs/adr/0054-resources-bindings-and-a-schema-with-two-roles.md)): a
  schema `<application>_<environment>` on the bound instance, an owner role that migrates and a
  runtime role that reads and writes, each logging in with a connection limit from the new
  `environments.databaseRoles`, their passwords in `ehos-data` and in the environment's namespace,
  a network rule letting only the application's pods reach the instance, and a grants Job, run as
  the owner with EHOS's own image, that gives the runtime role its privileges. It reports
  `DataReady`, and a deleted deployment keeps its data. In `ehos-data` the operator may write only
  such roles, `apps`'s schemas and their passwords' Secrets, and reads no Secret there.
- The operator runs a deployment's workload from `EhosDeployment`'s new `spec.serves`,
  `spec.health` and `spec.migrate` ([D-55](docs/adr/0055-operator-realises-environments-and-deployments.md),
  [D-56](docs/adr/0056-what-a-workload-is-given-at-start.md)): once its data is in place, a
  `Deployment` of the image by digest, run as a numeric user, probed on its health port and rolled
  out without taking the running copy down, whose init container migrates as the schema's owner; a
  `Service` per entry; an `Ingress` per public one, at `<application>.<environment>.<domain>` for
  `web` and `<application>-<entry>.<environment>.<domain>` for another; the rule admitting the
  ingress controller to them; and a `SECRET_KEY_BASE` made once. The workload is given exactly
  D-56's variables, the secret ones from Secrets. It reports `Ready`, and a deleted deployment
  takes all of it away. A spec the operator could not make, such as an entry on the health port or
  a name longer than a Service's, is refused by the definition.
- Deploying ([D-52](docs/adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md),
  [D-53](docs/adr/0053-stage-5-deploys-to-production-without-a-trial.md)):
  `POST /api/deployments?environment=<name>&image=<repository>@sha256:<digest>`, with an
  `ehos.manifest/v2` as its body, decides a deployment. It keeps the manifest as a version and
  puts it in force, binds each need and marks the application's binding used, and records the
  deployment `pending` with the image's digest and both of the manifest's; then it writes the
  `EhosApplication` and `EhosDeployment` objects, and the deployment is `activating`, or `failed`
  with the cluster's answer. It needs `ehos.application.deploy` there, and
  `ehos.application.register` as well when the manifest's authority is not the one in force. It is
  refused and recorded, with nothing written to the cluster, when a need cannot be bound (FM-28),
  when the manifest drops a database the application used there, when an entry is named as
  another application's entry in the environment, when an entry's name or a public address would
  be too long, and when another application's object would have the same name. An image is taken
  only by digest, in OCI's reference grammar, as `EhosDeployment`'s definition now requires too
  ([docs/manifest.md](docs/manifest.md#deploying-with-one)).
- The console's **Deploy** page, for a holder of `ehos.application.deploy`, deploys the same way:
  an environment, the image by digest and the manifest, pasted or uploaded, then the preview of
  what the deployment would do and every reason it would be refused, then the deployment of what
  the preview showed. It is refused, and recorded, when another version came into force after the
  preview. An application's page opens to a holder of `ehos.application.register` or
  `ehos.application.deploy`, with a tab for each environment where they hold either: the
  deployment in force, with its image and manifest digests, its state and its address, and the
  deployments and refusals before it, with why each failed or was refused. An environment's page
  lists what is deployed there, to whom those tabs would show it.
- The chart's new `environments.ingress` says what every application's `Ingress` carries: its class
  (Traefik's by default), its annotations and whether it asks for a certificate, and the operator's
  admission policy refuses any other class or annotation (#64). The new
  `environments.imagePullSecret` names a pull credential for a private registry, which the operator
  is given as a mounted file and copies into every environment's namespace as `ehos-pull`.
- On the local cluster, an application's address gets a certificate of its own from the cluster's
  CA, which moves to cert-manager's namespace behind the `ClusterIssuer` `ehos-local-ca`, confined by
  an admission policy to `ehos-system` for the console and to each environment's namespace for its
  own names, and pods resolve every name under `ehos.localhost` to Traefik
  ([D-62](docs/adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)).
  `mix ehos.cluster deploy` gives environments the pull credential `ehos-pull-credential` when
  `ehos-system` holds one.
- Status back, and what the operator undoes
  ([D-65](docs/adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md),
  [D-67](docs/adr/0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md)):
  - the operator writes an `EhosDeployment`'s `status.image`, the digest its serving pods run, the
    deployment it serves, and the conditions `Available` and `Progressing`. It keeps the last
    available spec in `status.lastAvailable`, and when a rollout stalls (`ProgressDeadlineExceeded`)
    it records the generation in `status.stalled` and applies that spec again, or, with none,
    scales the workload to zero, so a failing migration is not retried against production;
  - it watches the `Deployment`, `Service`, `Ingress` and `NetworkPolicy` objects it made, and a
    change to one, a `kubectl` edit or a deletion, is undone within one pass, as is a killed pod;
  - the governance plane reads every `EhosDeployment` every five seconds on each node, and moves
    each deployment `activating` → `active`, the ones before it `superseded`, or `failed` with the
    reason, once the operator's stall marker says so; a `pending` one left by a writer that died is
    written from the spec the decision kept, which a deployment's row now holds, and an object a late
    write overwrote is put right. Each move happens once, whichever node or writer sees it first,
    and the application's tab and `/environments/:name` show it at once.
- A page for when EHOS is unavailable (`unavailablePage` in the chart, on by default, Traefik
  only): while the governance plane has no ready pod, the console's address answers 503 with a page,
  styled from the design system's tokens, saying that EHOS is unavailable, that running
  applications keep serving, and that deploying, granting and creating environments wait until it
  returns; `/api`, `/.well-known` and `/schemas` answer 503 with the same as JSON. A small nginx in
  `ehos-system`, pinned by digest, which only the ingress controller reaches and which reaches
  nothing, serves it through Traefik `errors` middlewares on the console's Ingresses, the second of
  them new for the paths programs call. With it off, or under `--reuse-values` from an earlier
  release, there is one Ingress, as before. Nothing EHOS serves through its Ingress answers 503, so
  a 503 at its address means nothing was decided: `POST /api/deployments` answers 502 when the
  cluster does not take a decided deployment's objects.

### Changed

- **Breaking, for developers:** an application's schema is `ehos_<application>_<environment>`, and
  its roles `<schema>_owner` and `<schema>_app`, so every schema and role EHOS makes on a
  PostgreSQL server says it is EHOS's ([D-63](docs/adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md)).
  The `EhosDeployment` definition and the operator refuse the old form, so a binding made before
  is refused at its next deployment: run `mix ecto.reset` for the compose database, and
  `mix ehos.cluster down` and `up` for the local cluster. A name PostgreSQL would cut is refused
  when it is chosen: creating an environment, when an application with a database would get a
  schema longer than 57 characters in it, with the longest name that would fit; and an
  application's first database binding, when its schema would be too long in another environment.
  Each refusal is recorded.
- The governance plane's server writes `EhosEnvironment` objects, so its container carries its
  service account's token again; the migrations' does not. The operator gains two `ClusterRole`s.
- Creating an environment, in the console or with `Ehos.Release.create_environment/2`, writes its
  object to the cluster in the same decision, and is refused when the cluster refuses it or cannot
  be reached.
- An environment's name has at most 54 characters, since `ehos-env-<name>` is a namespace. Longer
  names made before stay.
- `helm upgrade --reuse-values` from an earlier release fails, naming the `environments` values it
  lacks: use `--reset-then-reuse-values`.
- An environment created before 0.3.0 has no object in the cluster. After upgrading, run
  `bin/ehos eval 'Ehos.Release.write_environment_objects()'` in the governance pod's `governance`
  container once: it writes the object of every environment, and the operator realises each.
- `governance.host` must be a lowercase DNS name, with no trailing dot, since the admission
  policies name it: a value that rendered before may now be refused.
- `EhosDeployment` requires `spec.health`: an object written before without it is refused on its
  next change, and the operator reports it `InvalidSpec` and makes nothing for it.
- The operator creates an environment's namespace with no annotation, and its policy refuses one
  (#64).

- A refused manifest lists at most 50 reasons, sorted, and then a line saying how many more there
  were, in the API's `errors.reasons` and on the console. A reason longer than 256 code points, which
  quotes a long string of the document, is cut. A crafted document could have more than 100,000
  reasons, or one as long as itself.
- A manifest whose `capabilities`, `roles` or `contracts` is an object, such as `{"0": {…}}`, or
  whose `engine` is an array, is refused as invalid; the schema has only arrays and an object there.
  An object of declarations was accepted before, with the array's digest.
- A manifest whose capability's `command`, role's name after `<application>.` or principal kind is
  longer than 63 characters is refused at submission, with the field named (D-48). Before, a role
  over 255 characters was accepted and activated, and binding it crashed the bindings page without
  a row in the audit record.
- A NUL character in anything a request sends, or bytes that are not UTF-8 in a page's path, are
  refused where the request enters, before anything decides
  ([D-49](docs/adr/0049-unstorable-text-is-refused-where-a-request-enters.md)). Over HTTP such a
  request is answered 400. In the console, a page is sent home and an event is not handled, each
  with a message. It is not recorded, as a request that cannot be decoded is not.
- A manifest that holds a NUL (`\u0000`) anywhere is refused, and recorded, with one reason that
  quotes nothing (D-49). One in a label was accepted before.
- A manifest submitted by someone who holds `ehos.application.register` neither at the whole
  platform nor at an application is refused before it is read
  ([D-50](docs/adr/0050-a-submission-is-refused-before-its-document-is-read.md)), and its row
  keeps nothing from it. The API answers 403, where a document that would not parse was answered
  422. A binding in one environment only no longer lets a document be validated.

### Fixed

- A manifest of thousands of capabilities, with roles naming thousands, took seconds to validate,
  because each name a role lists was looked up in a list; anyone with a credential for EHOS could
  send one. It is now linear in the document's size, and the document is validated before the
  decision's database transaction opens, so it holds no connection meanwhile. It is still recorded
  when refused.
- Binding a role to an agent read and decoded the version in force once for every capability the
  role grants, to check that the owner holds it, and once more for the role itself. The bind now
  reads it once, and a platform role bound to an agent reads it not at all.
- A manifest holding `null` in a capability's principals, or a list where a declaration should be,
  raised an error instead of being refused, and the refusal was not recorded.
- `null` in a role's capabilities is refused as "must not contain null", not with reasons naming
  an empty capability.
- A crafted event that sends something other than a string as a credential's audience, an
  invitation's address or an agent's name is refused and recorded, instead of crashing the page
  (D-39). An agent's name that is not a string is recorded as invalid, not as someone signed out.
- A password holding a NUL character is refused when it is set, and matches nothing at sign-in.
  bcrypt reads a password only up to its first NUL and ignores the rest, so one set as a NUL and
  twelve characters was the empty password, which a NUL alone signed in with. A password set in
  0.2.0 with a NUL later on still signs in with the part before it; only its owner could have set
  one, with a crafted request, and setting a new password ends it.

### Security

- The image takes Debian's security fixes when it is built, so it carries libpcre2-8-0
  10.46-1~deb13u3 and OpenSSL 3.5.7-1~deb13u3 rather than the deb13u2 the pinned
  `debian:trixie-20260918-slim` ships, for CVE-2026-103111 (high, an out-of-bounds write through a
  crafted regular expression in pcre2), CVE-2026-75804 (high, denial of service through OpenSSL's
  unenforced QUIC flow control) and CVE-2026-84782 (high, information disclosure through DTLS
  handshake retransmission). CI upgrades once per run, and the image it pushes reuses the layer it
  scanned. The image's packages now depend on when it is built as well as on the base image's
  digest.

- The audit record keeps what a caller sent only as far as an id would go (D-46): a role asked for
  that is not one, a refused agent's name, the path of an API request refused `disabled` and an
  environment the release command refused are cut to 64 code points, and each reason a manifest
  was refused to 256. A role that is one, and an agent's name once created, are kept whole. An
  unbinding keeps the binding's id only when it is a UUID. Before, a holder of
  `ehos.role_binding.manage` could have the bindings page keep a crafted id or role of any length
  in each refused row.
- Behind those cuts, every string in an audit row's `details`, a map's keys included, is kept to
  1,024 code points before the row is written, so a call site that forgets to cut what a caller sent
  keeps at most about 4 KiB of each string. A string the backstop changes, because it is longer,
  holds a NUL, is not UTF-8 or already ends as a changed one does, ends in `#` and its SHA-256 in
  hex, so two that differ stay apart. Nothing EHOS holds is that long today.
- The console's websocket refuses a frame, or a message sent across frames, larger than 256 KiB,
  where 10 MB and 8 MB were accepted. The long-poll fallback still reads up to 8 MB.
- What a row keeps of a caller's text can no longer stop it being written: a NUL in it is kept as
  U+FFFD, since jsonb holds none, and a manifest quoting a placeholder such as `%{x}` is refused
  rather than raising. An agent's name and an invited address are counted in code points, so one
  long grapheme is refused, not a crash. An id the bindings page sends, or a refusal keeps in a
  column, is a UUID only in its 36-character text form.

## [0.2.0] - 2026-09-28

Identity and the console, Stage 4 of the [roadmap](docs/ROADMAP.md). People sign in and receive
credentials, roles are bound in the console, and an application built on `ehos-contract` accepts a
credential when a grant exists and refuses it when not, while EHOS is stopped, with both outcomes
recorded. The record of what was proven, and on which build, is
[docs/evidence/stage-4.md](docs/evidence/stage-4.md).

### Added

- Sign-in to the console with a one-time link mailed to the person, or with an optional password,
  from `phx.gen.auth` (D-24). People join only by invitation: there is no public registration
  (D-35).
- `Ehos.Release.invite/1`, run as `bin/ehos eval 'Ehos.Release.invite("ada@example.com")'` in the
  governance plane, invites a person and prints a link that signs them in once, within 15 minutes.
  This is how the first person gets into a new installation, with or without a mail server.
  `mix ehos.invite EMAIL` does the same for the console run from source.
- Chart values `governance.url.scheme` and `governance.url.port`: the console's public address in
  the links EHOS sends. A missing value means `https` and 443.
- Chart values `governance.mail.*`: mail over SMTP, with TLS verified against the image's trust
  store and the server's name unless `governance.mail.smtp.tls=false` (D-36). Without
  `governance.mail.smtp.host`, EHOS sends no mail, and the console says so where it would have
  mailed.
- A migration that creates the `people` and `people_tokens` tables and the PostgreSQL `citext`
  extension. `bin/migrate` runs it before the governance plane starts.
- Principals, role bindings and the platform's own capabilities and roles (D-31, D-37). Every
  person is a principal that shares their id; a migration gives one to everyone invited before it.
  The capabilities under `ehos.` and the roles `ehos.administrator`,
  `ehos.application_administrator` and `ehos.platform_operator` are code, and every console page
  names the capability it needs.
- The first person the release command invites becomes `ehos.administrator` of the whole platform,
  and the command says so. Once someone is, it only invites (D-37).
- Environments, `production` or `ephemeral`, created with
  `bin/ehos eval 'Ehos.Release.create_environment("production", "production")'`, or
  `mix ehos.environment.create NAME --type TYPE` from source. They are rows in the governance
  database; writing them to the cluster comes in Stage 5.
- `/people` in the console: everyone invited, for those who hold `ehos.people.manage`.
- Application manifests, `ehos.manifest/v1` (D-32, D-38), with the schema in
  `docs/manifest.md`. A manifest uploaded at `/applications` creates its application or adds a
  version; the same authority uploaded again, in any order or formatting, changes nothing.
  Every reason a document is refused is listed, each naming its field.
- A version's digest is `sha256:` over the RFC 8785 form of the validated manifest, with its lists
  of declarations sorted (D-38). EHOS computes it and never takes one from the document.
- `/applications/NAME` activates a version in an environment, showing first what changes: the
  capabilities and roles added and removed, and who gains what when a role grows.
- Role bindings have a scope: the whole platform, one application, or one application in one
  environment, and a binding holds only inside its scope. An application's role is bound only in
  one environment (P-6).
- `/people` invites by email, and disables and re-enables people, for those who hold
  `ehos.people.manage` (D-31). The invitation is mailed; an installation without mail shows its
  link once instead, to pass on. A disabled person's sessions end at once and they cannot sign in;
  they keep their bindings, which grant nothing until they are re-enabled. Nobody can disable
  themselves, or the last person who administers the whole platform.
- A navigation in the console's sidebar, showing only the pages the signed-in person may open, with
  who is signed in and a link to sign out.
- The console is styled from the EmpoweredHouse design system, with Shugyo's shell: a sidebar, a
  theme control (system, light, dark) and the design system's type, served by the console itself
  (D-42). `docs/DESIGN.md` gives the rules.
- `/bindings` binds and unbinds roles, for those who hold `ehos.role_binding.manage`, inside the
  scopes where they hold it (D-31):
  - a platform role is refused to a binder who does not hold every capability it grants there;
  - an application role is bound in one environment of its own application, only if the version
    in force there has it;
  - an agent is never bound more than its owner holds, and holds only what its owner holds when
    asked: a binding its owner no longer covers stays, grants only what its owner still holds
    there, and is marked (FM-18, D-47);
  - the last administrator of the whole platform keeps their binding;
  - a binding whose role the version in force no longer has is marked, and grants nothing (D-32).
- `/me` shows a person the roles bound to them and to their agents, and creates agents. Agents are
  principals owned by a person, with no credentials yet (D-37).
- The audit record (D-39, D-46): a row that cannot be changed for each decision, allowed or refused,
  about the actions `Ehos.Audit` lists: sign-in, and sign-in links asked for and refused (opened in
  the browser as well as posted); invitations (the release command's too); a person's own email and
  password changes (a password the settings page itself rejects never reaches the decision);
  disabling and re-enabling; agents; bindings; manifests and their activation with what it changed;
  environments; credentials; and, when refused only, a review of what activating a version would
  change (whether or not the version and environment it names exist), a console page that needs a
  capability, and a disabled person's call to the API. No row keeps an address a person has not been
  given. Among what is not recorded: pages opened and lists read, signing out, and a request refused
  at authentication, such as an API call with no credential or an expired one; the rest is in the
  evidence record's deviations. `/audit` shows the rows inside the scopes where the viewer holds
  `ehos.audit.read`.
- An application administrator bound in one environment opens their application's page and sees
  and activates in that environment only. Each version on the page lists its roles with their
  capabilities.
- Credentials (D-33): `/credentials` issues the signed-in person a JWT signed with Ed25519 that
  lasts ten minutes, for one application in one environment or for EHOS's API. An application's
  credential carries, as `cap`, what the roles bound to the person there grant; where that is
  nothing, it is refused and recorded (FM-16).
- `GET /.well-known/jwks.json` publishes the public half of every signing key, each with its
  RFC 7638 thumbprint as `kid`.
- `POST /api/applications/manifests` submits a manifest with a credential for EHOS's API, as the
  upload at `/applications` does, and is recorded with `via: api`.
- Chart value `governance.signingKeys.existingSecret`. Without it the chart generates an Ed25519
  key once and keeps every key the secret holds across upgrades, as it keeps the session key. It
  is mounted into the governance plane's server only. The chart's README describes a manual
  rotation, and why `helm template` and Argo CD need all three generated secrets named.
- Chart value `governance.ingress.tls.secretName`: the Ingress serves the console's host over TLS
  with that secret's certificate. When the console's address is HTTPS too (`governance.url.scheme`,
  `https` by default), EHOS then redirects plain HTTP to HTTPS on the console's own host and sends
  HSTS. Whenever the public address is HTTPS, the session cookie is `Secure` and the
  console's socket accepts only that exact origin (D-45).
- `mix ehos.cluster ledger` builds `ledger`, the application of Stage 4's closing test
  (`test/apps/ledger`), and deploys it beside EHOS on the local cluster.

### Changed

- **Breaking, for developers:** the local cluster serves the console at `https://ehos.localhost`
  on port 443, not `http://ehos.localhost:8080` (D-45). Its certificate comes from a CA of the
  cluster's own, issued by cert-manager v1.21.2, and the CA's certificate is written to
  `_build/k3d/ca.crt`; pods reach EHOS by the same name. A cluster created before cannot be
  changed: `mix ehos.cluster down`, then `up`.
- Without mail, inviting again someone who has not joined shows the link only to a caller who could
  have bound each of their roles; otherwise it is refused (D-47). Today only a platform
  administrator can invite, so nobody is refused yet. Binding a role to someone who has not joined
  ends the sign-in links they hold: with mail they ask for a new one, without it they are invited
  again. Every change to role bindings, and disabling or re-enabling a person, now takes one lock
  before its checks, so an actor's own binding removed at that moment is not relied on.
- The API refuses a credential of a person disabled since it was issued as `disabled`, not
  `unknown_principal`, still with 401 (D-46). `unknown_principal` is left for a subject EHOS does
  not hold.
- **Breaking:** the governance plane's server connects to its database as `ehos_app`, a role that
  owns nothing. Only the migrations connect as the owner (D-39). With CloudNativePG the chart
  declares the role and generates its password. With an external database, create `ehos_app` and
  name its URL in `governance.database.runtimeSecretName`; `governance.database.secretName` is now
  the owner's URL, for migrations only. The chart refuses to render without the runtime URL.
  Release commands run in the governance container (`bin/ehos eval`) run as `ehos_app` too, so
  rolling back a migration needs the owner's URL.
- **Breaking:** the governance plane reaches an external database only over TLS with the server's
  certificate verified, against the CA in `governance.database.caSecretName` or, without one, the
  public CAs the image trusts (D-30). A database without TLS is refused unless
  `governance.database.tls=false`. In 0.1.0, leaving out `caSecretName` connected unencrypted.
  Outside the chart, `DATABASE_TLS=disable` does the same, and any other value but `verify` is
  refused.
- D-30 supersedes D-29: the same chart, with `bin/migrate`'s bounded wait for the database and the
  encryption above recorded as decided.

### Security

- mint 1.11.0, from 1.10.1, for CVE-2026-91043 (high, cookie fields in HTTP/2 responses bypass
  `max_header_list_size`; GHSA-9x8p-qrf4-jq7g), CVE-2026-92103 and CVE-2026-94194 (moderate;
  GHSA-q95c-ccq6-j5j6, GHSA-gvrc-75rc-7gj9). EHOS uses mint through `req` and `k8s`. hpax moves to
  1.1.0 with it, as mint 1.11.0 requires; Bandit, EHOS's HTTP server, decodes HTTP/2 headers with
  it too.

## [0.1.0] - 2026-09-24

The skeleton from Stage 3 of the [roadmap](docs/ROADMAP.md). EHOS builds, tests, and runs on the
kind of cluster it will run on in production. It has no features yet. The record of what was proven,
and on which build, is [docs/evidence/stage-3.md](docs/evidence/stage-3.md).

### Added

- One Phoenix application and one image, started either as the governance plane or as the operator
  by `EHOS_ROLE`, and nothing else (D-26). The image is built by digest and published to
  `ghcr.io/empoweredhouse/ehos`.
- The governance plane: a placeholder page, health endpoints on an internal port only
  (`/health/live`, `/health/ready` with a bounded database check), structured JSON logs in
  production, and `bin/migrate`, which waits for the database with a bounded retry.
- The operator, built on bonny. It opens no port, holds a leader-election lease, and writes the
  status of EHOS objects: `observedGeneration` and a `Ready` condition (D-28).
- EHOS's cluster objects `EhosEnvironment`, `EhosApplication` and `EhosDeployment`, version
  `v1alpha1` in API group `ehos.empowered.house`, all in the `ehos-system` namespace (D-28). The
  definitions are generated with `mix ehos.gen.crds`.
- The distribution chart `deploy/charts/ehos`, which installs the CRDs, both roles with their own
  service accounts and Roles, an Ingress for the console only, and a CloudNativePG database for the
  governance plane with TLS verified against its CA (D-29). The governance plane may write EHOS
  objects and nothing else, and carries no service account token.
- The governance plane keeps serving through a rollout: its pod pauses for 5 seconds before it
  stops, so the Ingress stops routing to it first, and then drains open requests for up to 15
  seconds, inside a 30-second grace period.
- `mix ehos.cluster up | deploy | status | down`: one command for a local k3d cluster on k3s 1.36
  with EHOS installed from its chart and reachable at `http://ehos.localhost:8080` (D-27).
- CI on every pull request: formatting, compilation with warnings as errors, credo, dialyzer,
  sobelow, dependency audit, boundary checks, tests with a coverage floor, chart checks
  (helm-unittest, kubeconform, helm-docs), documentation and workflow linters, the image built,
  scanned and smoke-tested in both roles, and cluster tests against a real k3s API server.
- `mix ehos.doctor` for the local toolchain and `mix ehos.review` for the pre-pull-request review
  mark.
