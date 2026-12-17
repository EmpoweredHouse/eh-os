defmodule Ehos.Cluster.V1Alpha1.EhosEnvironment do
  @moduledoc """
  `EhosEnvironment` v1alpha1: a separate instance of the platform, with its own data, credentials
  and policies (docs/architecture/operation/environments.md).

      apiVersion: ehos.empowered.house/v1alpha1
      kind: EhosEnvironment
      metadata:
        name: production
        namespace: ehos-system
      spec:
        type: production

  An ephemeral environment's spec also carries the quota and limits it got from its template over
  the chart's (D-98), and one that is not ephemeral those an administrator gave it, over the chart's
  (D-143). The operator applies them, holding them to the chart's ceiling again; one without them
  gets the chart's.
  """

  use Bonny.API.Version, hub: true

  alias Ehos.Cluster.Schema

  # D-98: as `Ehos.Cluster.Quota` holds them; the bounds keep what the API server stores small.
  @quantity %{type: :string, maxLength: 64}
  @resources %{
    type: :object,
    properties: %{cpu: @quantity, memory: @quantity, "ephemeral-storage": @quantity}
  }

  @impl true
  def manifest do
    struct!(defaults(),
      schema: %{
        openAPIV3Schema:
          Schema.object(
            %{
              type: :object,
              required: ["type"],
              properties: %{
                type: %{
                  type: :string,
                  enum: ["production", "ephemeral"],
                  description: "Production never expires; an ephemeral environment does."
                },
                quota: %{
                  type: :object,
                  maxProperties: 16,
                  additionalProperties: @quantity,
                  description:
                    "The environment's own ResourceQuota hard limits: an ephemeral one's from its template (D-98), any other's set through EHOS (D-143)."
                },
                eventsParkedRequests: %{
                  type: :array,
                  maxItems: 100,
                  "x-kubernetes-list-type": :map,
                  "x-kubernetes-list-map-keys": ["id"],
                  description:
                    "What people asked of the messages parked for events: to deliver one again or drop it, or every one of a durable consumer; the operator does each once (D-216).",
                  items: %{
                    type: :object,
                    required: ["id", "action", "consumer"],
                    properties: %{
                      id: %{type: :string, maxLength: 64},
                      action: %{type: :string, enum: ["deliver", "drop"]},
                      consumer: %{type: :string, maxLength: 255},
                      sequence: %{type: :integer, format: :int64, minimum: 1},
                      parkedId: %{
                        type: :string,
                        maxLength: 512,
                        description:
                          "The id of the parked copy at the sequence that the person saw: the operator acts on no other copy."
                      },
                      parkedAt: %{
                        type: :string,
                        format: :"date-time",
                        description:
                          "When the parked copy at the sequence that the person saw was parked."
                      }
                    }
                  }
                },
                limits: %{
                  type: :array,
                  maxItems: 16,
                  description:
                    "The environment's own LimitRange limits, as its quota is given (D-98, D-143).",
                  items: %{
                    type: :object,
                    required: ["type"],
                    properties: %{
                      type: %{type: :string, enum: ["Container"]},
                      defaultRequest: @resources,
                      default: @resources,
                      max: @resources,
                      min: @resources
                    }
                  }
                }
              },
              "x-kubernetes-validations": [
                # D-98: the operator seeds and drops data only where an environment says it is
                # ephemeral, so the type an environment was made with is the one it keeps.
                %{
                  rule: "self.type == oldSelf.type",
                  message: "An environment's type does not change."
                }
              ]
            },
            %{
              eventsAccountBytes: %{
                type: :integer,
                format: :int64,
                minimum: 1,
                description:
                  "The storage of the environment's account on the server for events, which every account's together must fit (D-206)."
              },
              eventsParked: %{
                type: :object,
                description:
                  "The messages for events that a subscriber did not take, parked in the environment's account, as the operator's last pass left them (D-216).",
                properties: %{
                  readTo: %{type: :integer, format: :int64, minimum: 0},
                  advisoriesSince: %{type: :string, format: :"date-time"},
                  unseen: %{type: :integer, format: :int64, minimum: 0},
                  unknownPasses: %{type: :integer, format: :int64, minimum: 0},
                  full: %{type: :boolean},
                  count: %{type: :integer, format: :int64, minimum: 0},
                  # #2289: so that a person sees the count of the applications they may see.
                  counts: %{
                    type: :array,
                    maxItems: 256,
                    "x-kubernetes-list-type": :atomic,
                    description:
                      "How many parked messages the durable consumers of each application have, from the operator's last pass that read them.",
                    items: %{
                      type: :object,
                      required: ["application", "count"],
                      properties: %{
                        application: %{type: :string, maxLength: 63},
                        count: %{type: :integer, format: :int64, minimum: 0}
                      }
                    }
                  },
                  messages: %{
                    type: :array,
                    maxItems: 100,
                    "x-kubernetes-list-type": :atomic,
                    items: %{
                      type: :object,
                      required: ["consumer", "application", "event", "engineConsumer"],
                      properties: %{
                        sequence: %{type: :integer, format: :int64, minimum: 1},
                        streamSequence: %{type: :integer, format: :int64, minimum: 1},
                        consumer: %{type: :string, maxLength: 255},
                        application: %{type: :string, maxLength: 63},
                        event: %{type: :string, maxLength: 255},
                        engineConsumer: %{type: :string, maxLength: 255},
                        id: %{type: :string, maxLength: 512},
                        publishedAt: %{type: :string, format: :"date-time"},
                        parkedAt: %{type: :string, format: :"date-time"},
                        at: %{type: :string, format: :"date-time"},
                        deliveries: %{type: :integer, format: :int64, minimum: 0},
                        reason: %{type: :string, maxLength: 1024}
                      }
                    }
                  },
                  lost: %{
                    type: :array,
                    maxItems: 100,
                    "x-kubernetes-list-type": :atomic,
                    items: %{
                      type: :object,
                      required: ["consumer", "application", "event", "engineConsumer"],
                      properties: %{
                        sequence: %{type: :integer, format: :int64, minimum: 1},
                        streamSequence: %{type: :integer, format: :int64, minimum: 1},
                        consumer: %{type: :string, maxLength: 255},
                        application: %{type: :string, maxLength: 63},
                        event: %{type: :string, maxLength: 255},
                        engineConsumer: %{type: :string, maxLength: 255},
                        id: %{type: :string, maxLength: 512},
                        publishedAt: %{type: :string, format: :"date-time"},
                        parkedAt: %{type: :string, format: :"date-time"},
                        at: %{type: :string, format: :"date-time"},
                        deliveries: %{type: :integer, format: :int64, minimum: 0},
                        reason: %{type: :string, maxLength: 1024}
                      }
                    }
                  },
                  handled: %{
                    type: :array,
                    maxItems: 100,
                    "x-kubernetes-list-type": :atomic,
                    items: %{type: :string, maxLength: 64}
                  },
                  waiting: %{
                    type: :array,
                    maxItems: 100,
                    "x-kubernetes-list-type": :atomic,
                    description:
                      "The requests that the operator could not do, each with why, as the last pass that reached it said: a copy that does not fit the room of its publisher's stream, or one NATS takes no more, whose sequence it names (D-218).",
                    items: %{
                      type: :object,
                      required: ["id", "reason"],
                      properties: %{
                        id: %{type: :string, maxLength: 64},
                        sequence: %{type: :integer, format: :int64, minimum: 1},
                        reason: %{type: :string, maxLength: 1024}
                      }
                    }
                  }
                }
              },
              eventsRevokedUsers: %{
                type: :array,
                maxItems: 1000,
                "x-kubernetes-list-type": :atomic,
                description:
                  "The NATS users of bus proxies the environment's account revokes, each with when it was revoked, kept as long as a user lasts (D-206).",
                items: %{
                  type: :object,
                  required: ["user", "at"],
                  properties: %{
                    user: %{type: :string, maxLength: 64},
                    at: %{type: :integer, format: :int64, minimum: 0}
                  }
                }
              },
              eventsStreams: %{
                type: :array,
                maxItems: 1024,
                "x-kubernetes-list-type": :set,
                description:
                  "The streams the operator made on the server for events, one for each application that publishes there (D-206).",
                items: %{type: :string, maxLength: 63}
              },
              eventsDelivery: %{
                type: :array,
                # As `Ehos.Operator.Nats.Delivery.recorded/0`, which the chart's limit of
                # consumers is held to (#2113).
                maxItems: 256,
                "x-kubernetes-list-type": :map,
                "x-kubernetes-list-map-keys": ["consumer"],
                description:
                  "How each durable consumer for events takes its messages, read on the operator's last pass (D-206).",
                items: %{
                  type: :object,
                  required: [
                    "consumer",
                    "application",
                    "event",
                    "engineConsumer",
                    "waiting",
                    "unacknowledged",
                    "redelivered",
                    "ackFloor",
                    "floor",
                    "problems"
                  ],
                  properties: %{
                    consumer: %{type: :string, maxLength: 255},
                    application: %{type: :string, maxLength: 63},
                    event: %{type: :string, maxLength: 255},
                    engineConsumer: %{type: :string, maxLength: 255},
                    waiting: %{type: :integer, format: :int64, minimum: 0},
                    unacknowledged: %{type: :integer, format: :int64, minimum: 0},
                    redelivered: %{type: :integer, format: :int64, minimum: 0},
                    ackFloor: %{type: :integer, format: :int64, minimum: 0},
                    floor: %{type: :integer, format: :int64, minimum: 0},
                    since: %{type: :string, format: :"date-time"},
                    missedAt: %{type: :string, format: :"date-time"},
                    # Atomic, not a set: a server-side apply drops an empty set, and the
                    # status is refused for a required field it lacks (#2180).
                    problems: %{
                      type: :array,
                      maxItems: 4,
                      "x-kubernetes-list-type": :atomic,
                      items: %{type: :string, enum: ["missed", "blocked", "atRisk", "stuck"]}
                    }
                  }
                }
              },
              eventsAwaited: %{
                type: :array,
                # As `eventsDelivery`: no account has more consumers (#2299).
                maxItems: 256,
                "x-kubernetes-list-type": :map,
                "x-kubernetes-list-map-keys": ["consumer"],
                description:
                  "Each durable consumer a grant names that the operator has not made yet, and since when it wants it: once made, the consumer starts 5 minutes before that (D-206). The time holds only while the deployment that names the consumer keeps its uid and generation.",
                items: %{
                  type: :object,
                  required: ["consumer", "since"],
                  properties: %{
                    consumer: %{type: :string, maxLength: 255},
                    since: %{type: :string, format: :"date-time"},
                    deployment: %{type: :string, maxLength: 63},
                    generation: %{type: :integer, minimum: 1}
                  }
                }
              },
              eventsStreamsLost: %{
                type: :array,
                maxItems: 1024,
                "x-kubernetes-list-type": :map,
                "x-kubernetes-list-map-keys": ["stream"],
                description:
                  "The streams the server lost with its store, which the operator made again, and when it found each so: a person resets those publishers' relays (D-206).",
                items: %{
                  type: :object,
                  required: ["stream", "at"],
                  properties: %{
                    stream: %{type: :string, maxLength: 63},
                    at: %{type: :string, format: :"date-time"}
                  }
                }
              }
            }
          )
      },
      subresources: %{status: %{}},
      additionalPrinterColumns: [
        %{name: "Type", type: :string, jsonPath: ".spec.type"},
        Schema.ready_column(),
        Schema.age_column()
      ]
    )
  end
end
