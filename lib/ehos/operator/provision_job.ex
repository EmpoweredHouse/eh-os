defmodule Ehos.Operator.ProvisionJob do
  @moduledoc """
  Builds the Job that makes a binding's roles and schema on a PostgreSQL database outside the
  installation (D-170), and reads its result back from its pod's log.

  The Job runs in `ehos-data`, EHOS's own image, `Ehos.Operator.Provision`, connected as the
  managing role: its pod takes the role's name and password from the administrator's Secret, and
  the binding's two roles' passwords from the Secrets the operator wrote there, each of which the
  operator names and never reads. It takes the host, the port, the database and the
  `administratorRole` from the chart's settings for the resource, and verifies the server against
  `ehos-data-ca-<resource>`, as the check Job does (`Ehos.Operator.ResourceCheckJob`). Its pod
  carries one label, `resource_label/0` with the resource's name, which the chart's network rule
  for that resource selects. The admission policy admits a Job there only as this module writes
  it.

  The same command, asked to remove (`removal_job/5`), drops the binding's roles and groups once
  the reclaim Job has dropped its schema, and, run before it, says whether there is a schema of the
  binding's to drop (D-100, D-170). It mounts no role's password.
  """

  alias Ehos.Cluster.Room
  alias Ehos.Operator.{Binding, Environment, Provision, ResourceCheckJob}

  @resource_label "ehos.empowered.house/resource-provision"
  @ca_path "/etc/ehos/resource-ca"
  @call "Ehos.Operator.Provision.run()"

  # As the check's: a pull on a node that lacks the image, a connection, and statements of 20
  # seconds at most. Admission takes no more.
  @deadline_seconds 300
  # A finished Job is kept this long, so its result is read and a refusal is not retried at once:
  # the next pass after it is gone runs it again.
  @ttl_seconds 300

  @doc "The one label a provisioning Job and its pod carry: the resource it provisions on."
  @spec resource_label() :: String.t()
  def resource_label, do: @resource_label

  @doc "The command a provisioning Job runs, which admission holds it to."
  @spec command() :: [String.t()]
  def command, do: ["/app/bin/ehos", "eval", @call]

  @doc """
  The Job's name: the application's, and a digest of everything it provisions with, where the
  database is, the image, the limits, the `administratorRole`, the channel binding (D-240),
  whether the binding's data is dropped with it or was ready before, what the check's pass signed
  in with (`checked`), `copies`, the uids of the two passwords' copies in the environment, which
  change when a password does, and the governance plane's decision the
  deployment carries: so a change of any of them, and each deployment, runs it again, and the same
  deployment does not. #1737: a deployment of an unchanged binding runs it too, so data dropped
  by hand is seen (`DataGone`), and a binding started again without data gets its schema.
  """
  @spec name(
          Binding.t(),
          Environment.external_resource(),
          Environment.t(),
          %{Binding.role() => String.t()},
          checked()
        ) :: String.t()
  def name(binding, entry, settings, copies, checked) do
    digest =
      :crypto.hash(
        :sha256,
        Enum.join(
          [
            binding.application,
            binding.environment,
            binding.resource,
            entry.host,
            entry.port,
            entry.database,
            entry.managing_role_secret,
            entry.administrator_role || "",
            entry.channel_binding,
            settings.image,
            settings.owner_connection_limit,
            settings.runtime_connection_limit,
            Enum.join(settings.data_pull_secrets, ","),
            copies.owner,
            copies.app,
            binding.reclaim,
            binding.data_ready,
            binding.decision || "",
            checked.ca_digest,
            checked.role
          ],
          "\n"
        )
      )

    named(binding, digest)
  end

  @typedoc "When a removal Job runs: before the reclaim Job, or after it."
  @type phase :: :before_reclaim | :after_reclaim

  @doc """
  The name of the Job that removes `binding`'s roles and groups in `phase`, for the deleted
  deployment whose uid is `deployment`: the application's, and a digest of the binding, where the
  database is, the phase and the deployment, apart from every provisioning's. A teardown of a
  deployment of the same name made again reads no result of an earlier one's Job.
  """
  @spec removal_name(
          Binding.t(),
          Environment.external_resource(),
          Environment.t(),
          phase(),
          String.t()
        ) :: String.t()
  def removal_name(binding, entry, settings, phase, deployment) do
    named(
      binding,
      :crypto.hash(
        :sha256,
        Enum.join(
          [
            "remove",
            phase,
            deployment,
            binding.application,
            binding.environment,
            binding.resource,
            entry.host,
            entry.port,
            entry.database,
            # D-240: a removal refused at one binding runs again as a new Job at another.
            entry.channel_binding,
            settings.image
          ],
          "\n"
        )
      )
    )
  end

  # A Job's name is at most 63 characters: 15 for the prefix, 36 for the application, 11 for the
  # digest, which covers the whole name. A provisioning and a removal of one application share the
  # prefix, so that each waits for the other's Job to finish (`Data.External`).
  defp named(binding, hash) do
    digest = hash |> Base.encode16(case: :lower) |> binary_part(0, 10)
    prefix(binding) <> digest
  end

  defp prefix(binding), do: "ehos-provision-#{String.slice(binding.application, 0, 36)}-"

  @typedoc """
  What the pass of the resource's check signed in with (`Ehos.Operator.ResourceCheck.signed_in_with/2`):
  the SHA-256 of the CA, and the managing role. The Job refuses to sign in with another (#1720).
  """
  @type checked :: %{ca_digest: String.t(), role: String.t()}

  @doc """
  The provisioning Job for `binding` on the database outside the installation `entry`, as the
  chart's settings list it, named for `copies` and `checked` (`name/5`).
  """
  @spec job(
          Binding.t(),
          Environment.external_resource(),
          Environment.t(),
          %{Binding.role() => String.t()},
          checked()
        ) :: map()
  def job(binding, entry, settings, copies, checked) do
    built(
      binding,
      settings,
      name(binding, entry, settings, copies, checked),
      variables(binding, entry, settings, checked)
    )
  end

  @doc """
  The Job that drops `binding`'s two roles and two groups on the database outside the installation
  `entry`, for the deleted deployment whose uid is `deployment`, in `phase`: before the reclaim Job, it drops them only when the binding has no schema
  there, and says so otherwise; after it, it drops them (D-100, D-170).
  """
  @spec removal_job(
          Binding.t(),
          Environment.external_resource(),
          Environment.t(),
          phase(),
          String.t()
        ) :: map()
  def removal_job(binding, entry, settings, phase, deployment) do
    built(
      binding,
      settings,
      removal_name(binding, entry, settings, phase, deployment),
      chart_variables(entry, settings) ++
        [
          %{"name" => "EHOS_APPLICATION", "value" => binding.application},
          %{"name" => "EHOS_ENVIRONMENT", "value" => binding.environment},
          %{"name" => "EHOS_ACTION", "value" => "remove"}
        ]
    )
  end

  defp built(binding, settings, name, variables) do
    labels = %{@resource_label => binding.resource}

    %{
      "apiVersion" => "batch/v1",
      "kind" => "Job",
      "metadata" => %{
        "name" => name,
        "namespace" => Binding.data_namespace(),
        "labels" => labels
      },
      "spec" => %{
        "backoffLimit" => 0,
        "activeDeadlineSeconds" => @deadline_seconds,
        "ttlSecondsAfterFinished" => @ttl_seconds,
        "template" => %{
          "metadata" => %{"labels" => labels},
          "spec" => pod(binding, settings, variables)
        }
      }
    }
  end

  defp pod(binding, settings, variables) do
    Map.merge(
      %{
        "restartPolicy" => "Never",
        "automountServiceAccountToken" => false,
        # D-243: no variable for each Service in the namespace.
        "enableServiceLinks" => false,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 65_534,
          "runAsGroup" => 65_534,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "provision",
            "image" => settings.image,
            "command" => command(),
            "env" => variables,
            "resources" => Room.grants_job(),
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "readOnlyRootFilesystem" => true,
              "capabilities" => %{"drop" => ["ALL"]}
            },
            "volumeMounts" => [
              %{"name" => "resource-ca", "mountPath" => @ca_path, "readOnly" => true},
              %{"name" => "tmp", "mountPath" => "/tmp"}
            ]
          }
        ],
        "volumes" => [
          %{
            "name" => "resource-ca",
            "configMap" => %{"name" => ResourceCheckJob.ca_name(binding.resource)}
          },
          Environment.tmp_volume(settings)
        ]
      },
      pull_secrets(settings.data_pull_secrets)
    )
  end

  defp pull_secrets([]), do: %{}

  defp pull_secrets(names),
    do: %{"imagePullSecrets" => Enum.map(names, &%{"name" => &1})}

  # The chart's values for the resource and the limits first, in the order admission has them;
  # then the binding's and what the check's pass signed in with, which admission holds to their
  # patterns, and the two that say what the governance plane recorded of the binding, each only
  # when it is set.
  defp variables(binding, entry, settings, checked) do
    chart_variables(entry, settings) ++
      [
        %{"name" => "EHOS_APPLICATION", "value" => binding.application},
        %{"name" => "EHOS_ENVIRONMENT", "value" => binding.environment},
        secret("EHOS_OWNER_PASSWORD", Binding.outside_secret_name(binding, :owner), "password"),
        secret("EHOS_RUNTIME_PASSWORD", Binding.outside_secret_name(binding, :app), "password"),
        %{"name" => "EHOS_CHECKED_CA_DIGEST", "value" => checked.ca_digest},
        %{"name" => "EHOS_CHECKED_ROLE", "value" => checked.role}
      ] ++
      flag(binding.reclaim, "EHOS_RECLAIM", "delete") ++
      flag(binding.data_ready, "EHOS_DATA_READY", "true")
  end

  defp flag(true, name, value), do: [%{"name" => name, "value" => value}]
  defp flag(false, _name, _value), do: []

  defp chart_variables(entry, settings) do
    [
      # Any role but governance: the release reads no database settings then.
      %{"name" => "EHOS_ROLE", "value" => "operator"},
      %{"name" => "PGHOST", "value" => entry.host},
      %{"name" => "PGPORT", "value" => Integer.to_string(entry.port)},
      %{"name" => "PGDATABASE", "value" => entry.database},
      secret("PGUSER", entry.managing_role_secret, "username"),
      secret("PGPASSWORD", entry.managing_role_secret, "password"),
      %{"name" => "PGSSLROOTCERT", "value" => @ca_path <> "/ca.crt"},
      # D-240: the entry's channel binding, which admission holds to the chart's value.
      %{
        "name" => "PGCHANNELBINDING",
        "value" => Ehos.ChannelBinding.to_variable(entry.channel_binding)
      }
    ] ++
      administrator(entry.administrator_role) ++
      [
        %{
          "name" => "EHOS_OWNER_CONNECTION_LIMIT",
          "value" => Integer.to_string(settings.owner_connection_limit)
        },
        %{
          "name" => "EHOS_RUNTIME_CONNECTION_LIMIT",
          "value" => Integer.to_string(settings.runtime_connection_limit)
        }
      ]
  end

  defp administrator(nil), do: []
  defp administrator(role), do: [%{"name" => "EHOS_ADMINISTRATOR_ROLE", "value" => role}]

  defp secret(name, secret, key),
    do: %{
      "name" => name,
      "valueFrom" => %{"secretKeyRef" => %{"name" => secret, "key" => key}}
    }

  @doc """
  The result in a provisioning pod's `log`: the last line that starts with `Provision.marker/0`,
  decoded, or `:error` when there is none, or it is not a result: whether it provisioned, or
  removed, a reason and a message.

      iex> Ehos.Operator.ProvisionJob.result(~s(ehos-provision {"provisioned":false,"reason":"SchemaTaken","message":"No."}\\n))
      {:ok, %{"provisioned" => false, "reason" => "SchemaTaken", "message" => "No."}}
      iex> Ehos.Operator.ProvisionJob.result(~s(ehos-provision {"removed":true,"reason":"Removed","message":"Dropped."}))
      {:ok, %{"removed" => true, "reason" => "Removed", "message" => "Dropped."}}
      iex> Ehos.Operator.ProvisionJob.result(~s(ehos-provision {"provisioned":true}))
      :error
      iex> Ehos.Operator.ProvisionJob.result("** (ArgumentError) EHOS_APPLICATION is not one EHOS sets\\n")
      :error
  """
  @spec result(String.t()) :: {:ok, Provision.result()} | :error
  def result(log) do
    marker = Provision.marker()

    log
    |> String.split("\n")
    |> Enum.filter(&String.starts_with?(&1, marker))
    |> List.last()
    |> decoded(marker)
  end

  defp decoded(nil, _marker), do: :error

  defp decoded(line, marker) do
    case Jason.decode(String.replace_prefix(line, marker, "")) do
      {:ok, %{"reason" => reason, "message" => message} = result}
      when is_binary(reason) and is_binary(message) ->
        done(result)

      _other ->
        :error
    end
  end

  defp done(%{"provisioned" => done} = result) when is_boolean(done), do: {:ok, result}
  defp done(%{"removed" => done} = result) when is_boolean(done), do: {:ok, result}
  defp done(_result), do: :error
end
