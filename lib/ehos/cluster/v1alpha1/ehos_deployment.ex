defmodule Ehos.Cluster.V1Alpha1.EhosDeployment do
  @moduledoc """
  `EhosDeployment` v1alpha1: one application's image, identified by its digest, in one
  environment (docs/architecture/operation/deployment-lifecycle.md).

      apiVersion: ehos.empowered.house/v1alpha1
      kind: EhosDeployment
      metadata:
        name: payroll-production
        namespace: ehos-system
      spec:
        application: payroll
        environment: production
        image: registry.example.com/payroll@sha256:<64 hex characters>
        serves:
          - {name: web, port: 4000, public: true}
        health: {port: 4001, ready: /health/ready, live: /health/live}
        migrate: [/app/bin/migrate]
        data:
          resource: shared
          schema: ehos_payroll_production

  The API server rejects an image referenced by tag: what runs must be byte for byte what was
  verified.

  `serves`, `health` and `migrate` are the workload's, copied by the governance plane from the
  manifest it validated (D-55): the operator never reads a manifest. `public` is what EHOS decided
  to expose, not what the developer asked for. `migrate` runs as the schema's owner before the
  workload starts, so it needs `data`.

  `seed` is the application's seed command, with the seed profile its environment's template
  named, if any. The governance plane writes it in an ephemeral environment only; the
  operator runs it after `migrate`, as the schema's owner, so it needs `data`, and refuses it in an
  environment whose `EhosEnvironment` does not say it is ephemeral.

  `secrets` are the secrets the manifest declares, each with the path in OpenBao and the
  version the governance plane resolved it to, and whether the manifest pinned it, never a value.
  The operator reads a path only when it is the application's own, in this environment or in a
  template, with its own role, and gives the workload each value as the name in upper case.

  `egress` are the hosts outside the installation the manifest names, each with its port,
  held to `ehos.yaml/v5`'s rules: a DNS name, never an address, a pattern or a name only a network
  inside answers, each host and port once. The operator gives the workload a proxy that admits
  them and nothing else.

  `domains` are the domains of the company's own mapped to its public entries, which the
  governance plane writes from its own record of each mapping, never from a manifest: the entry,
  the domain, and its two marks, `switched` once sign-in returns to the domain, so the workload
  runs there, and `removing` while the mapping is removed, so the entry's canonical address serves
  again. The operator serves each domain beside the entry's canonical address, and withdraws that
  address once the spec that marks it switched is available; it reports each domain's certificate
  in `status.domains`.

  `data` is the binding the governance plane resolved for the manifest's database: the data
  resource, a CloudNativePG `Cluster` in `ehos-data`, and the schema,
  `ehos_<application>_<environment>`, which also names its two roles, `<schema>_owner` and
  `<schema>_app`. The operator provisions it (D-55). Without it the deployment needs no database.
  """

  use Bonny.API.Version, hub: true

  alias Ehos.Cluster.Schema

  @image_by_digest Ehos.Cluster.image_by_digest()

  # An application's name (Ehos.Cluster.application_name/0) and an environment's
  # (Ehos.Environments.Environment), which reach object names and API paths.
  @application Ehos.Cluster.application_name()
  @environment ~S"^[a-z0-9]([-a-z0-9]{0,52}[a-z0-9])?$"

  # A CloudNativePG Cluster's name, and a schema's (Ehos.Resources): 57 leaves room for `_owner`.
  @resource ~S"^[a-z]([-a-z0-9]{0,48}[a-z0-9])?$"
  @schema ~S"^[a-z][a-z0-9_]{0,56}$"

  # ehos.yaml/v1's own bounds (priv/schemas/ehos.yaml/v1.json): a serve's name is a Kubernetes
  # port name, a port is from 1024, and a path is printable ASCII from a slash.
  @serve_name ~S"^[a-z](-?[a-z0-9])*$"
  @path ~S"^/[!-~]*$"
  @port %{type: :integer, minimum: 1024, maximum: 65_535}

  # D-155: a mapped domain as the governance plane keeps it, which Ehos.Operator.Workload reads
  # from here.
  @mapped_domain ~S"^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\.)+[a-z]([-a-z0-9]{0,61}[a-z0-9])?$"

  # ehos.yaml/v5's host (priv/schemas/ehos.yaml/v5.json) and the names it refuses beside the
  # schema (Ehos.Applications.EhosYaml.V5.inside/0), which a test holds this list to.
  @host ~S"^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$"
  # D-41: an integration event's versioned name, and a field it carries, as the manifest holds them.
  @event ~S"^[a-z][a-z0-9-]*(\.[a-z][a-z0-9_]*)+\.v[1-9][0-9]*$"
  @event_field ~S"^[a-z][a-z0-9_]*$"
  # D-206: an engine consumer, `<contract id>:inbox:<name>`.
  @consumer ~S"^[a-z][a-z0-9-]*(\.[a-z][a-z0-9_]*)+:inbox:[a-z][a-z0-9_]*$"
  @inside ~w(local localhost localdomain internal intranet private svc arpa invalid test example
             onion alt home corp lan)

  # ehos.yaml/v7's compute (priv/schemas/ehos.yaml/v7.json), which a test holds these to.
  @cpu ~S"^(?:[0-9]{1,6}m|[0-9]{1,3}(?:\.[0-9]{1,3})?)$"
  @memory ~S"^[0-9]{1,15}(?:Ki|Mi|Gi|Ti|k|M|G|T)$"

  @doc false
  # D-143: the operator holds an EhosDeployment's compute to the same forms, as a second check.
  @spec compute_patterns() :: %{cpu: String.t(), memory: String.t()}
  def compute_patterns, do: %{cpu: @cpu, memory: @memory}

  @doc false
  # D-155: the operator holds a mapped domain to the same form, as a second check.
  @spec mapped_domain_pattern() :: String.t()
  def mapped_domain_pattern, do: @mapped_domain

  @doc """
  The least memory a workload may ask for, in bytes: 16Mi (D-143). A container given less cannot
  start: the runtime refuses a limit below a few mebibytes, and a release needs far more.
  `ehos.yaml/v7` and the operator both hold `compute.memory` to it.
  """
  @spec memory_floor() :: pos_integer()
  def memory_floor, do: 16 * 1024 * 1024

  @impl true
  def manifest do
    struct!(defaults(),
      schema: %{
        openAPIV3Schema:
          %{
            type: :object,
            required: ["application", "environment", "image", "health"],
            # D-54, D-63: the schema is the application's in the environment, and a binding a
            # deployment was given does not move; the operator provisions nothing else (D-55).
            "x-kubernetes-validations": [
              %{
                rule:
                  "!has(self.data) || self.data.schema == " <>
                    "('ehos_' + self.application + '_' + self.environment).replace('-', '_')",
                message: "spec.data.schema must be ehos_<application>_<environment>, with - as _."
              },
              # D-170: the binding does not move; whether its data was ready is the governance
              # plane's word, which a later deployment adds. An earlier decision in force, written
              # again over a later one's late write (Ehos.Deployments.Realisation), may lack it.
              %{
                rule:
                  "!has(oldSelf.data) || (has(self.data) && " <>
                    "self.data.resource == oldSelf.data.resource && " <>
                    "self.data.schema == oldSelf.data.schema && " <>
                    "has(self.data.reclaim) == has(oldSelf.data.reclaim) && " <>
                    "(!has(self.data.reclaim) || self.data.reclaim == oldSelf.data.reclaim))",
                message: "spec.data does not move once given."
              },
              # D-196: the place the register resolved may be added to a binding that has none,
              # never taken away, and its provider kept. Its host, port and database are the
              # operator's to hold to the settings: a host given again with or without its
              # trailing dot is no move (#1774).
              %{
                rule:
                  "!has(oldSelf.data) || !has(oldSelf.data.location) || " <>
                    "(has(self.data.location) && " <>
                    "self.data.location.provider == oldSelf.data.location.provider)",
                message: "spec.data.location is not taken away, nor its provider changed."
              },
              %{
                rule:
                  "self.application == oldSelf.application && " <>
                    "self.environment == oldSelf.environment",
                message: "A deployment's application and environment do not change."
              },
              # D-175: a registered workload never changes its kind, and a utility service keeps
              # no data, signs no one in and reads no people or mail.
              %{
                rule:
                  "(has(self.kind) ? self.kind : 'application') == " <>
                    "(has(oldSelf.kind) ? oldSelf.kind : 'application')",
                message: "A deployment's kind does not change."
              },
              %{
                rule:
                  "!has(self.kind) || self.kind != 'service' || " <>
                    "(!has(self.data) && !has(self.signIn) && !has(self.people) && " <>
                    "!has(self.mail) && (!has(self.serves) || self.serves.all(s, !s.public)))",
                message:
                  "A utility service has no spec.data, spec.signIn, spec.people or spec.mail, " <>
                    "and no public entry."
              },
              # D-175: an application calls utility services it asks for, and a utility service
              # has callers; neither the other.
              %{
                rule:
                  "!has(self.calls) || (!(has(self.kind) && self.kind == 'service') && " <>
                    "has(self.services) && self.calls.all(c, c.service in self.services))",
                message: "spec.calls names only services an application's spec.services asks for."
              },
              %{
                rule: "!has(self.callers) || (has(self.kind) && self.kind == 'service')",
                message: "Only a utility service has spec.callers."
              },
              %{
                rule: "!has(self.services) || !(self.application in self.services)",
                message: "spec.services names other workloads, not its own."
              },
              # D-41, D-206: the bus proxy lets an application publish only under its own name, and
              # the durable consumers it is given are its own; a utility service has neither. The
              # governance plane writes no other, and these hold any other writer to it.
              %{
                rule:
                  "!has(self.publishes) || " <>
                    "self.publishes.all(p, p.name.startsWith(self.application + '.'))",
                message: "spec.publishes names only events under the application's own name."
              },
              %{
                rule:
                  "!has(self.subscribes) || self.subscribes.all(s, " <>
                    "!s.name.startsWith(self.application + '.') && " <>
                    "s.consumers.all(c, c.startsWith(self.application + '.')))",
                message:
                  "spec.subscribes names events of other applications, each taken by consumers " <>
                    "of the application's own."
              },
              %{
                rule:
                  "!has(self.kind) || self.kind != 'service' || " <>
                    "(!has(self.publishes) && !has(self.subscribes))",
                message: "A utility service has no spec.publishes or spec.subscribes."
              },
              %{
                rule: "!has(self.migrate) || has(self.data)",
                message: "spec.migrate runs as the schema's owner, so it needs spec.data."
              },
              %{
                rule: "!has(self.seed) || has(self.data)",
                message: "spec.seed runs as the schema's owner, so it needs spec.data."
              },
              %{
                rule:
                  "!has(self.serves) || " <>
                    "self.serves.all(s, self.serves.exists_one(t, t.port == s.port))",
                message: "Each entry of spec.serves has a port of its own."
              },
              %{
                rule: "!has(self.serves) || self.serves.all(s, s.port != self.health.port)",
                message: "No entry of spec.serves uses the health port, which is never exposed."
              },
              # D-69: sign-in returns to the host of the entry web (D-68).
              %{
                rule:
                  "!has(self.signIn) || " <>
                    "(has(self.serves) && self.serves.exists(s, s.name == 'web' && s.public))",
                message: "spec.signIn needs a public entry web, where sign-in returns."
              },
              %{
                rule: "!has(self.signIn) || !(self.application in self.signIn.applications)",
                message: "spec.signIn.applications names other applications, not its own."
              },
              # D-155 (#1250): a domain is mapped to an entry the workload serves publicly, and is
              # mapped once.
              %{
                rule:
                  "!has(self.domains) || self.domains.all(d, has(self.serves) && " <>
                    "self.serves.exists(s, s.name == d.entry && s.public))",
                message: "Each of spec.domains is mapped to a public entry of spec.serves."
              },
              %{
                rule:
                  "!has(self.domains) || " <>
                    "self.domains.all(d, self.domains.exists_one(e, e.name == d.name))",
                message: "Each domain of spec.domains is mapped once."
              },
              # D-55: an entry's Service, and its Ingress and host label when it is public, are
              # named <application> for web and <application>-<entry> otherwise.
              %{
                rule:
                  "!has(self.serves) || self.serves.all(s, " <>
                    "size(self.application) + (s.name == 'web' ? 0 : size(s.name) + 1) <= 63)",
                message:
                  "Each entry's name, <application> for web and <application>-<entry> " <>
                    "otherwise, is at most 63 characters."
              }
            ],
            properties: properties(:spec)
          }
          |> Schema.object(%{
            grantsJob: %{
              type: :string,
              description: "The grants Job that last succeeded for this binding (D-54)."
            },
            image: %{
              type: :string,
              pattern: "^sha256:[a-f0-9]{64}$",
              description:
                "The digest every serving pod of the current workload reports in imageID (D-55)."
            },
            deployment: %{
              type: :string,
              maxLength: 64,
              description: "The spec's deployment: the decision the conditions describe (D-65)."
            },
            lastAvailable: %{
              type: :object,
              properties: properties(:copy),
              description:
                "The last spec that became available, which a stalled rollout gets back (D-65)."
            },
            lastAvailableFrom: %{
              type: :string,
              maxLength: 32,
              description:
                "What the workload of lastAvailable was made for, so a pass that finds that " <>
                  "workload running knows which spec its pods run (#2001)."
            },
            sessionsEnded: %{
              type: :object,
              required: ["deployment", "at"],
              properties: %{
                deployment: %{type: :string, maxLength: 64},
                at: %{type: :string, format: :"date-time"}
              },
              description:
                "The deployment whose rollout ended the database sessions on its binding first, " <>
                  "and when their ends were applied (D-149)."
            },
            stalled: %{
              type: :integer,
              format: :int64,
              description:
                "The generation whose rollout stalled, which is not applied again (D-65)."
            },
            stalledDeployment: %{
              type: :string,
              maxLength: 64,
              description:
                "The deployment whose rollout stalled: a spec that carries it stays stalled " <>
                  "whatever its generation (D-185)."
            },
            domains: %{
              type: :array,
              maxItems: 16,
              description:
                "Each mapped domain as the operator last saw it (D-155): its certificate, and " <>
                  "whether its entry's canonical address is Served, Issuing or Withdrawn.",
              items: %{
                type: :object,
                required: ["entry", "name", "certificate", "canonical"],
                properties: %{
                  entry: %{type: :string, maxLength: 15},
                  name: %{type: :string, maxLength: 200},
                  canonical: %{type: :string, enum: ["Served", "Issuing", "Withdrawn"]},
                  certificate: %{
                    type: :object,
                    required: ["ready"],
                    description: "The domain's Certificate, as cert-manager reports it.",
                    properties: %{
                      ready: %{type: :string, enum: ["True", "False", "Unknown"]},
                      reason: %{type: :string, maxLength: 256},
                      message: %{type: :string, maxLength: 32_768},
                      notAfter: %{type: :string, format: :"date-time"},
                      lastFailureTime: %{type: :string, format: :"date-time"},
                      failedIssuanceAttempts: %{type: :integer, minimum: 0}
                    }
                  }
                }
              }
            },
            clientKey: %{
              type: :object,
              description:
                "The public half of the workload's client key, when it signs people in: the " <>
                  "JWK the governance plane checks its sign-in assertions against (D-64, D-68).",
              required: ~w(kty crv x use alg kid),
              properties: %{
                kty: %{type: :string, enum: ["OKP"]},
                crv: %{type: :string, enum: ["Ed25519"]},
                x: %{type: :string, pattern: "^[A-Za-z0-9_-]{43}$"},
                use: %{type: :string, enum: ["sig"]},
                alg: %{type: :string, enum: ["Ed25519"]},
                kid: %{type: :string, pattern: "^[A-Za-z0-9_-]{43}$"}
              }
            }
          })
          # One deployment per application and environment, which the operator's objects there
          # are named after.
          |> Map.put(:"x-kubernetes-validations", [
            %{
              rule: "self.metadata.name == self.spec.application + '-' + self.spec.environment",
              message: "An EhosDeployment is named <application>-<environment>."
            }
          ])
      },
      subresources: %{status: %{}},
      additionalPrinterColumns: [
        %{name: "Application", type: :string, jsonPath: ".spec.application"},
        %{name: "Environment", type: :string, jsonPath: ".spec.environment"},
        Schema.ready_column(),
        Schema.age_column()
      ]
    )
  end

  # D-226: since when each engine consumer's grant is in force, keyed on the consumer, so that
  # admission compares an item of the spec with its own old value; an item removed and added
  # again, or an object made again, is not compared.
  defp granted(kind) do
    items = %{
      type: :object,
      required: ["consumer", "since"],
      properties: %{
        consumer: %{type: :string, maxLength: 255, pattern: @consumer},
        # Whole seconds, in UTC.
        since: %{
          type: :string,
          format: "date-time",
          maxLength: 20,
          pattern: "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"
        }
      }
    }

    items =
      if kind == :spec,
        do:
          Map.put(items, :"x-kubernetes-validations", [
            %{
              rule: "self.since >= oldSelf.since",
              message:
                "A grant's time never moves earlier: the operator would not make its durable " <>
                  "consumer again (D-226)."
            }
          ]),
        else: items

    %{
      type: :array,
      maxItems: 20,
      "x-kubernetes-list-type": :map,
      "x-kubernetes-list-map-keys": ["consumer"],
      description:
        "Since when the grant of each engine consumer is in force without a break, which the " <>
          "governance plane writes (D-226): the operator starts its durable consumer there, and " <>
          "makes again one an earlier grant made.",
      items: items
    }
  end

  # The spec's fields: the spec itself, and the copy of the last available one in status (D-65),
  # which carries no rule of the spec's, since the API server checks those on the spec only, and no
  # rule that compares a value with its old one: the copy moves to whichever spec became available.
  defp properties(kind) do
    %{
      # The pattern already holds it to 63; the length bounds the cost the API server estimates for
      # the rules that compare names with it (D-41).
      application: %{
        type: :string,
        maxLength: Ehos.Cluster.max_application_name(),
        pattern: @application,
        description: "The name of the EhosApplication."
      },
      environment: %{
        type: :string,
        pattern: @environment,
        description: "The name of the EhosEnvironment."
      },
      deployment: %{
        type: :string,
        maxLength: 64,
        description:
          "The governance plane's id for the decision this spec carries (D-65). The " <>
            "workload is built without it."
      },
      kind: %{
        type: :string,
        enum: ["application", "service"],
        description:
          "What the workload is, an application's when absent (D-175). A utility service's " <>
            "pods carry a label of their own and open no connection to the other pods of " <>
            "their environment."
      },
      image: %{
        type: :string,
        pattern: @image_by_digest,
        maxLength: Ehos.Cluster.max_image_length(),
        description:
          "The image, pinned by digest: <registry>[:<port>]/<repository>@sha256:<digest>."
      },
      serves: %{
        type: :array,
        maxItems: 16,
        "x-kubernetes-list-type": :map,
        "x-kubernetes-list-map-keys": ["name"],
        description: "Each endpoint the workload listens on, and whether EHOS exposes it.",
        items: %{
          type: :object,
          required: ["name", "port", "public"],
          properties: %{
            name: %{type: :string, maxLength: 15, pattern: @serve_name},
            port: @port,
            public: %{
              type: :boolean,
              description: "Whether EHOS exposes it outside the installation (D-55)."
            }
          }
        }
      },
      signIn: %{
        type: :object,
        description:
          "Present when the manifest declares sign_in (D-69): the workload signs people in " <>
            "through EHOS, and applications names the others its pages get credentials for.",
        required: ["applications"],
        properties: %{
          # Atomic, not a set: a server-side apply drops a set once it is empty, and the API server
          # then refuses the deployment for a required field it lacks (#2181). A rule keeps each
          # name once instead.
          applications: %{
            type: :array,
            maxItems: 16,
            "x-kubernetes-list-type": :atomic,
            "x-kubernetes-validations": [
              %{
                rule: "self.all(a, self.exists_one(b, b == a))",
                message: "signIn names each other application once (D-69)."
              }
            ],
            # The API server prices the rule from a string's maxLength, never from its pattern.
            items: %{
              type: :string,
              maxLength: Ehos.Cluster.max_application_name(),
              pattern: @application
            }
          }
        }
      },
      people: %{
        type: :string,
        enum: ["read"],
        description:
          "Present when the manifest's needs.people asks to read the company's people (D-81): " <>
            "the workload is given a client key to identify itself to EHOS with, as for signIn."
      },
      peopleAccess: %{
        type: :object,
        description:
          "What the workload asks of the people, beside people, when its ehos.yaml says it in " <>
            "parts (D-259): whose people it lists, and whether it asks what they may do in it. " <>
            "The governance plane reads it; the operator does not. Without it, people asks for " <>
            "everyone in the company.",
        required: ["list"],
        properties: %{
          list: %{type: :string, enum: ["company", "application"]},
          capabilities: %{type: :string, enum: ["check"]}
        }
      },
      mail: %{
        type: :object,
        description:
          "Present when the manifest's needs.mail asks to send mail through EHOS (D-140): the " <>
            "workload is given a client key to identify itself to EHOS with, as for people.",
        required: ["level"],
        properties: %{
          level: %{type: :string, enum: ["internal", "external"]},
          replyDomains: %{
            type: :array,
            maxItems: 8,
            "x-kubernetes-list-type": :set,
            items: %{
              type: :string,
              maxLength: 253,
              pattern: @host,
              "x-kubernetes-validations": [
                %{
                  rule: "!self.matches('\\\\.(#{Enum.join(@inside, "|")})$')",
                  message: "A reply domain is never a name no mail from outside reaches (D-140)."
                }
              ]
            }
          }
        }
      },
      compute: %{
        type: :object,
        description:
          "Present when the manifest's needs.compute asks for CPU or memory (D-143): cpu is " <>
            "each container's request, with no CPU limit, and memory both its request and its " <>
            "limit. A key left out takes the LimitRange's default.",
        minProperties: 1,
        properties: %{
          cpu: %{type: :string, maxLength: 20, pattern: @cpu},
          memory: %{type: :string, maxLength: 20, pattern: @memory}
        }
      },
      health: %{
        type: :object,
        required: ["port", "ready", "live"],
        description: "Where the workload is probed: a port never exposed, and two paths.",
        properties: %{
          port: @port,
          ready: %{type: :string, maxLength: 256, pattern: @path},
          live: %{type: :string, maxLength: 256, pattern: @path}
        }
      },
      migrate: %{
        type: :array,
        minItems: 1,
        maxItems: 32,
        description: "The command and its arguments that migrate the schema, as its owner.",
        items: %{type: :string, minLength: 1, maxLength: 1024}
      },
      seed: %{
        type: :object,
        required: ["command"],
        description:
          "The application's seed, run after migrate as the schema's owner, in an ephemeral " <>
            "environment only (D-98).",
        properties: %{
          command: %{
            type: :array,
            minItems: 1,
            maxItems: 32,
            description: "The command and its arguments that seed the schema.",
            items: %{type: :string, minLength: 1, maxLength: 1024}
          },
          profile: %{
            type: :string,
            pattern: "^[a-z0-9_]{1,63}$",
            description:
              "The seed profile its environment's template named, given to it as " <>
                "EHOS_SEED_PROFILE."
          }
        }
      },
      # D-135: each host and port once, kept by the list's own type; the names only a network inside
      # answers, by a rule on the host, whose length the schema bounds.
      egress: %{
        type: :array,
        maxItems: 32,
        "x-kubernetes-list-type": :map,
        "x-kubernetes-list-map-keys": ["host", "port"],
        description:
          "The hosts outside the installation the manifest names (D-135), each reached over TLS " <>
            "on its port, through a proxy the operator gives the workload.",
        items: %{
          type: :object,
          required: ["host", "port"],
          "x-kubernetes-validations": [
            %{
              rule: "!self.host.matches('\\\\.(#{Enum.join(@inside, "|")})$')",
              message: "A host is never a name only a network inside answers (D-135)."
            }
          ],
          properties: %{
            host: %{type: :string, maxLength: 253, pattern: @host},
            port: %{type: :integer, minimum: 1, maximum: 65_535}
          }
        }
      },
      # D-41, D-206: each name once, kept by the lists' own types, within the manifest's bounds.
      publishes: %{
        type: :array,
        maxItems: 100,
        "x-kubernetes-list-type": :map,
        "x-kubernetes-list-map-keys": ["name"],
        description:
          "The integration events the manifest publishes (D-41), each with the fields it " <>
            "carries: the bus proxy lets the application publish these alone (D-206).",
        items: %{
          type: :object,
          required: ["name", "fields"],
          properties: %{
            name: %{type: :string, maxLength: 255, pattern: @event},
            # Atomic, as signIn's applications (#2181). The governance plane names each field
            # once, from a manifest that refuses one twice.
            fields: %{
              type: :array,
              maxItems: 100,
              "x-kubernetes-list-type": :atomic,
              items: %{type: :string, maxLength: 63, pattern: @event_field}
            }
          }
        }
      },
      subscribes: %{
        type: :array,
        maxItems: 100,
        "x-kubernetes-list-type": :map,
        "x-kubernetes-list-map-keys": ["name"],
        description:
          "The integration events of other applications the manifest subscribes to (D-41), " <>
            "each with the engine consumers that take it: the operator keeps a durable consumer " <>
            "for each (D-206).",
        items: %{
          type: :object,
          required: ["name", "consumers"],
          properties: %{
            name: %{type: :string, maxLength: 255, pattern: @event},
            consumers: %{
              type: :array,
              minItems: 1,
              maxItems: 20,
              "x-kubernetes-list-type": :set,
              items: %{type: :string, maxLength: 255, pattern: @consumer}
            },
            granted: granted(kind)
          }
        }
      },
      # D-175: each name once, kept by the lists' own types.
      services: %{
        type: :array,
        maxItems: 16,
        "x-kubernetes-list-type": :set,
        description:
          "The utility services the manifest asks to call (D-175), by name. The workload is " <>
            "given the address only of those spec.calls names.",
        items: %{type: :string, pattern: @application}
      },
      calls: %{
        type: :array,
        maxItems: 16,
        "x-kubernetes-list-type": :map,
        "x-kubernetes-list-map-keys": ["service"],
        description:
          "The utility services whose service agreement holds there, which the governance " <>
            "plane writes from its record (D-175), each with the entry it is called on and its " <>
            "port: the workload is given each one's address as EHOS_SERVICE_<NAME>_URL.",
        items: %{
          type: :object,
          required: ["service", "entry", "port"],
          properties: %{
            service: %{type: :string, pattern: @application},
            entry: %{type: :string, maxLength: 15, pattern: @serve_name},
            port: @port
          }
        }
      },
      callers: %{
        type: :array,
        maxItems: Ehos.Cluster.max_callers(),
        "x-kubernetes-list-type": :set,
        description:
          "On a utility service, the applications whose service agreement holds there, which " <>
            "the governance plane writes from its record (D-175): the operator admits their " <>
            "pods to the service's on the ports it serves, and no other pod.",
        items: %{type: :string, pattern: @application}
      },
      # D-155 (#1250): each entry once, kept by the list's own type; each domain once, by a rule on
      # the spec. A domain as the governance plane keeps it: lowercase A-labels, no trailing dot,
      # at most 200 characters, at least two labels. That it is under an allowed domain, never the
      # console's host, the operator's admission policy holds.
      domains: %{
        type: :array,
        maxItems: 16,
        "x-kubernetes-list-type": :map,
        "x-kubernetes-list-map-keys": ["entry"],
        description:
          "The domains of the company's own mapped to the workload's public entries (D-155), " <>
            "written by the governance plane from its record of each mapping.",
        items: %{
          type: :object,
          required: ["entry", "name"],
          properties: %{
            entry: %{type: :string, maxLength: 15, pattern: @serve_name},
            name: %{type: :string, maxLength: 200, pattern: @mapped_domain},
            switched: %{
              type: :boolean,
              description:
                "Sign-in returns to the domain, so the workload runs there: PHX_HOST is the " <>
                  "domain when the entry is the one PHX_HOST names."
            },
            removing: %{
              type: :boolean,
              description:
                "The mapping is being removed: the entry's canonical address serves again."
            }
          }
        }
      },
      # D-99: each name once, kept by the list's own type rather than a rule, whose cost the API
      # server bounds; that a path is the application's own the operator checks (the rule
      # comparing it with the application and environment costs more than the schema may).
      secrets: %{
        type: :array,
        maxItems: 32,
        "x-kubernetes-list-type": :map,
        "x-kubernetes-list-map-keys": ["name"],
        description:
          "The secrets the manifest declares, each resolved to a version of a value in " <>
            "OpenBao (D-99), never the value: the operator gives the workload each as its name " <>
            "in upper case.",
        items: %{
          type: :object,
          required: ["name", "path", "version"],
          properties: %{
            name: %{type: :string, maxLength: 63, pattern: "^[a-z][a-z0-9_]{0,62}$"},
            path: %{
              type: :string,
              maxLength: 256,
              pattern:
                "^(environments|templates)/[a-z0-9][-a-z0-9]*/[a-z][-a-z0-9]*/[a-z][a-z0-9_]*$",
              description:
                "Where the value is, under OpenBao's ehos mount: an environment's value, or a " <>
                  "template's default."
            },
            version: %{type: :integer, minimum: 1, maximum: 2_147_483_647},
            versionId: %{
              type: :string,
              pattern: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
              description:
                "EHOS's id of the version, which no value set after a deletion shares, though " <>
                  "OpenBao numbers it the same: the operator's Secret is named by it too."
            },
            pinned: %{
              type: :boolean,
              description:
                "Whether the manifest pinned the version, which a rotation then leaves (FM-25)."
            }
          }
        }
      },
      data: %{
        type: :object,
        required: ["resource", "schema"],
        description: "The data binding the governance plane resolved (D-54).",
        properties: %{
          resource: %{
            type: :string,
            pattern: @resource,
            description:
              "The data resource: a CloudNativePG Cluster in ehos-data, or a database " <>
                "outside the installation that the chart lists (D-170)."
          },
          schema: %{
            type: :string,
            pattern: @schema,
            description: "The schema, ehos_<application>_<environment>, and its roles' prefix."
          },
          reclaim: %{
            type: :string,
            enum: ["delete"],
            description:
              "delete: the operator drops the schema, its roles and their passwords when the " <>
                "deployment is deleted, which the governance plane asks only in an ephemeral " <>
                "environment, and which the operator refuses in a production one (D-100). " <>
                "Without it, they are kept (D-54)."
          },
          location: %{
            type: :object,
            required: ["provider"],
            description:
              "Where the register says the resource is, which the operator acts at alone " <>
                "(D-196): an instance's provider, or a database outside the installation's " <>
                "provider, host, port and database.",
            "x-kubernetes-validations": [
              %{
                rule:
                  "self.provider == 'external' ? " <>
                    "(has(self.host) && has(self.port) && has(self.database)) : " <>
                    "(!has(self.host) && !has(self.port) && !has(self.database))",
                message:
                  "spec.data.location names a host, a port and a database for a database " <>
                    "outside the installation, and none for an instance."
              }
            ],
            properties: %{
              provider: %{type: :string, enum: ["cloudnativepg", "external"]},
              host: %{type: :string, minLength: 1, maxLength: 254},
              port: %{type: :integer, minimum: 1, maximum: 65_535},
              database: %{type: :string, minLength: 1, maxLength: 63}
            }
          },
          ready: %{
            type: :boolean,
            description:
              "true: an earlier deployment of this binding had its data ready, as the " <>
                "governance plane recorded it. On a database outside the installation the " <>
                "provisioning Job then makes no schema that is not there (D-170)."
          }
        }
      }
    }
  end
end
