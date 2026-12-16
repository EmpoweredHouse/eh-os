defmodule Ehos.Operator.ResourceCheckJob do
  @moduledoc """
  Builds the Job that checks a PostgreSQL database outside the installation (D-170), and reads its
  result back from its pod's log.

  The Job runs in `ehos-data`, EHOS's own image, `Ehos.Operator.ResourceCheck`, connected as the
  managing role: its pod takes the role's name and password from the administrator's Secret, which
  the operator names and never reads. It takes the host, the port, the database, the version and
  the `administratorRole` from the chart's settings for the resource, and verifies the server
  against `ehos-data-ca-<resource>`, the copy of the entry's `ca` alone that the chart writes in
  `ehos-data`. Its pod carries one label, `resource_label/0` with the resource's name, which the
  chart's network rule for that resource selects: it reaches the entry's ranges on its port, and
  names and the API as every pod in `ehos-data` does. The admission policy admits a Job there only
  as this module writes it.
  """

  alias Ehos.Cluster.Room
  alias Ehos.Operator.{Binding, Environment, ResourceCheck}

  @resource_label "ehos.empowered.house/resource-check"
  @generation "ehos.empowered.house/generation"
  @object_uid "ehos.empowered.house/object-uid"
  @ca_path "/etc/ehos/resource-ca"
  @call "Ehos.Operator.ResourceCheck.run()"

  # A check that has not finished by then has failed: its image pulled on a node that lacks it,
  # three connections of 10 seconds each, and statements of 20 at most. Admission takes no more.
  @deadline_seconds 300
  # A finished Job is deleted once its result is read; this removes one the operator never read.
  @ttl_seconds 3_600

  @doc "The one label a check Job and its pod carry: the resource it checks."
  @spec resource_label() :: String.t()
  def resource_label, do: @resource_label

  @doc "The annotation on a check Job that names the generation of the object it checks."
  @spec generation_annotation() :: String.t()
  def generation_annotation, do: @generation

  @doc "The uid of the object a check Job was made for, or nil."
  @spec object_uid(map()) :: String.t() | nil
  def object_uid(job), do: get_in(job, ["metadata", "annotations", @object_uid])

  @doc "The command a check Job runs, which admission holds it to."
  @spec command() :: [String.t()]
  def command, do: ["/app/bin/ehos", "eval", @call]

  @doc """
  The name of the `ConfigMap` in `ehos-data` and of the trust-manager `Bundle` that hold the
  entry's `ca` alone, which the chart writes.

      iex> Ehos.Operator.ResourceCheckJob.ca_name("billing-db")
      "ehos-data-ca-billing-db"
  """
  @spec ca_name(String.t()) :: String.t()
  def ca_name(resource), do: "ehos-data-ca-" <> resource

  @doc """
  The Job's name: the resource's, and a digest of the generation it checks and `started`, the
  time the operator asked for it, so each check is a Job of its own.
  """
  @spec name(String.t(), integer(), DateTime.t()) :: String.t()
  def name(resource, generation, started) do
    digest =
      :crypto.hash(
        :sha256,
        Enum.join([resource, generation, DateTime.to_iso8601(started)], "\n")
      )
      |> Base.encode16(case: :lower)
      |> binary_part(0, 10)

    # A Job's name is at most 63 characters: 11 for the prefix, 40 for the resource, 11 for the
    # digest, which covers the whole name.
    "ehos-check-#{String.slice(resource, 0, 40)}-#{digest}"
  end

  @doc """
  The check Job for `resource`, as the chart's settings list it, checking `generation` of its
  object, whose uid is `uid`, asked for at `started`.
  """
  @spec job(
          String.t(),
          String.t(),
          Environment.external_resource(),
          integer(),
          DateTime.t(),
          Environment.t()
        ) :: map()
  def job(resource, uid, entry, generation, started, settings) do
    labels = %{@resource_label => resource}

    %{
      "apiVersion" => "batch/v1",
      "kind" => "Job",
      "metadata" => %{
        "name" => name(resource, generation, started),
        "namespace" => Binding.data_namespace(),
        "labels" => labels,
        "annotations" => %{
          @generation => Integer.to_string(generation),
          @object_uid => uid
        }
      },
      "spec" => %{
        "backoffLimit" => 0,
        "activeDeadlineSeconds" => @deadline_seconds,
        "ttlSecondsAfterFinished" => @ttl_seconds,
        "template" => %{
          "metadata" => %{"labels" => labels},
          "spec" => pod(resource, entry, settings)
        }
      }
    }
  end

  defp pod(resource, entry, settings) do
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
            "name" => "check",
            "image" => settings.image,
            "command" => command(),
            "env" => variables(entry),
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
          %{"name" => "resource-ca", "configMap" => %{"name" => ca_name(resource)}},
          Environment.tmp_volume(settings)
        ]
      },
      pull_secrets(settings.data_pull_secrets)
    )
  end

  # D-170: as the keeper pulls EHOS's image in ehos-data, with the copies the installer makes there.
  defp pull_secrets([]), do: %{}

  defp pull_secrets(names),
    do: %{"imagePullSecrets" => Enum.map(names, &%{"name" => &1})}

  defp variables(entry) do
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
      },
      %{"name" => "EHOS_RESOURCE_VERSION", "value" => Integer.to_string(entry.version)}
    ] ++ administrator(entry.administrator_role)
  end

  defp administrator(nil), do: []
  defp administrator(role), do: [%{"name" => "EHOS_ADMINISTRATOR_ROLE", "value" => role}]

  defp secret(name, secret, key),
    do: %{
      "name" => name,
      "valueFrom" => %{"secretKeyRef" => %{"name" => secret, "key" => key}}
    }

  @doc """
  The result in a check pod's `log`: the last line that starts with `ResourceCheck.marker/0`,
  decoded, or `:error` when there is none, or it is not a result with at least one line, each
  with its name, whether it passed and its message.

      iex> Ehos.Operator.ResourceCheckJob.result(~s(starting\\nehos-resource-check {"checks":[{"name":"reachable","passed":false,"message":"No."}]}\\n))
      {:ok, %{"checks" => [%{"name" => "reachable", "passed" => false, "message" => "No."}]}}
      iex> Ehos.Operator.ResourceCheckJob.result(~s(ehos-resource-check {"checks":[{}]}))
      :error
      iex> Ehos.Operator.ResourceCheckJob.result("** (RuntimeError) stopped\\n")
      :error
  """
  @spec result(String.t()) :: {:ok, ResourceCheck.result()} | :error
  def result(log) do
    marker = ResourceCheck.marker()

    log
    |> String.split("\n")
    |> Enum.filter(&String.starts_with?(&1, marker))
    |> List.last()
    |> decoded(marker)
  end

  defp decoded(nil, _marker), do: :error

  defp decoded(line, marker) do
    case Jason.decode(String.replace_prefix(line, marker, "")) do
      {:ok, %{"checks" => [_first | _rest] = lines} = result} -> lines(result, lines)
      _other -> :error
    end
  end

  # Each line a name, whether it passed, and what it found, as the status holds it.
  defp lines(result, lines) do
    if Enum.all?(lines, &line?/1), do: {:ok, result}, else: :error
  end

  defp line?(%{"name" => name, "passed" => passed, "message" => message}),
    do: is_binary(name) and is_boolean(passed) and is_binary(message)

  defp line?(_line), do: false
end
