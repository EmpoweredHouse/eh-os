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
  database is, the image, the limits, the `administratorRole`, and `copies`, the uids of the two
  passwords' copies in the environment, which change when a password does: so a change of any of
  them runs it again, and an unchanged binding does not.
  """
  @spec name(Binding.t(), Environment.external_resource(), Environment.t(), %{
          Binding.role() => String.t()
        }) :: String.t()
  def name(binding, entry, settings, copies) do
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
            settings.image,
            settings.owner_connection_limit,
            settings.runtime_connection_limit,
            Enum.join(settings.data_pull_secrets, ","),
            copies.owner,
            copies.app
          ],
          "\n"
        )
      )
      |> Base.encode16(case: :lower)
      |> binary_part(0, 10)

    # A Job's name is at most 63 characters: 15 for the prefix, 36 for the application, 11 for
    # the digest, which covers the whole name.
    "ehos-provision-#{String.slice(binding.application, 0, 36)}-#{digest}"
  end

  @doc """
  The provisioning Job for `binding` on the database outside the installation `entry`, as the
  chart's settings list it, named for `copies` (`name/4`).
  """
  @spec job(Binding.t(), Environment.external_resource(), Environment.t(), %{
          Binding.role() => String.t()
        }) :: map()
  def job(binding, entry, settings, copies) do
    labels = %{@resource_label => binding.resource}

    %{
      "apiVersion" => "batch/v1",
      "kind" => "Job",
      "metadata" => %{
        "name" => name(binding, entry, settings, copies),
        "namespace" => Binding.data_namespace(),
        "labels" => labels
      },
      "spec" => %{
        "backoffLimit" => 0,
        "activeDeadlineSeconds" => @deadline_seconds,
        "ttlSecondsAfterFinished" => @ttl_seconds,
        "template" => %{
          "metadata" => %{"labels" => labels},
          "spec" => pod(binding, entry, settings)
        }
      }
    }
  end

  defp pod(binding, entry, settings) do
    Map.merge(
      %{
        "restartPolicy" => "Never",
        "automountServiceAccountToken" => false,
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
            "env" => variables(binding, entry, settings),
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
  # then the binding's, which admission holds to their patterns.
  defp variables(binding, entry, settings) do
    [
      # Any role but governance: the release reads no database settings then.
      %{"name" => "EHOS_ROLE", "value" => "operator"},
      %{"name" => "PGHOST", "value" => entry.host},
      %{"name" => "PGPORT", "value" => Integer.to_string(entry.port)},
      %{"name" => "PGDATABASE", "value" => entry.database},
      secret("PGUSER", entry.managing_role_secret, "username"),
      secret("PGPASSWORD", entry.managing_role_secret, "password"),
      %{"name" => "PGSSLROOTCERT", "value" => @ca_path <> "/ca.crt"}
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
        },
        %{"name" => "EHOS_APPLICATION", "value" => binding.application},
        %{"name" => "EHOS_ENVIRONMENT", "value" => binding.environment},
        secret("EHOS_OWNER_PASSWORD", Binding.secret_name(binding, :owner), "password"),
        secret("EHOS_RUNTIME_PASSWORD", Binding.secret_name(binding, :app), "password")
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
  decoded, or `:error` when there is none, or it is not a result: whether it provisioned, a reason
  and a message.

      iex> Ehos.Operator.ProvisionJob.result(~s(ehos-provision {"provisioned":false,"reason":"SchemaTaken","message":"No."}\\n))
      {:ok, %{"provisioned" => false, "reason" => "SchemaTaken", "message" => "No."}}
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
      {:ok, %{"provisioned" => provisioned, "reason" => reason, "message" => message} = result}
      when is_boolean(provisioned) and is_binary(reason) and is_binary(message) ->
        {:ok, result}

      _other ->
        :error
    end
  end
end
