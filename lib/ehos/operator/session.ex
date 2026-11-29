defmodule Ehos.Operator.Session do
  @moduledoc """
  Builds what the operator makes for a person's database session (D-171), from its `EhosSession`
  and the binding of its application × environment: in `ehos-data`, the role's Secret, which
  holds the verifier the `EhosSession` carries and never a password, and the role's
  `DatabaseRole`, which signs in until the session's end, within 3 connections, as a member of one
  group of the binding's schema, and is dropped with its object.

  For a session `ehos_s_k3v9q0w2m7d1x8c4b6na` at the read level on `ledger` in `production`,
  bound to `shared`:

    * the Secret `ehos-role-ehos-s-k3v9q0w2m7d1x8c4b6na`, with the role's name and the verifier;
    * the `DatabaseRole` `ehos-s-k3v9q0w2m7d1x8c4b6na`, a member of `ehos_ledger_production_read`.

  Its end is the same object without sign-in, without the group, and `validUntil` the moment it
  ended (`ending/2`). While it lives, its `validUntil` moves earlier with the session's end
  (`moved_end/2`). The admission policy admits a session's role in these shapes alone.
  """

  alias Ehos.Operator.Binding

  @enforce_keys [:name, :role, :application, :environment, :level, :verifier, :end, :created]
  defstruct @enforce_keys

  @typedoc "A session, as its `EhosSession` asks it."
  @type t :: %__MODULE__{
          name: String.t(),
          role: String.t(),
          application: String.t(),
          environment: String.t(),
          level: Binding.group(),
          verifier: String.t(),
          end: DateTime.t(),
          created: DateTime.t()
        }

  @data Binding.data_namespace()
  @cnpg "postgresql.cnpg.io/v1"
  @session_label "ehos.empowered.house/session"
  @touched "ehos.empowered.house/touched"
  @environment ~r/\A[a-z0-9]([-a-z0-9]{0,52}[a-z0-9])?\z/
  # D-171: a session's role signs in at most three times at once.
  @connection_limit 3

  @doc "The label on a session's `DatabaseRole` and Secret naming its `EhosSession`."
  @spec session_label() :: String.t()
  def session_label, do: @session_label

  @doc """
  The annotation the operator puts on a session's `DatabaseRole`, counting how many times it
  touched the object so CloudNativePG reconciles it again (D-171).
  """
  @spec touched_annotation() :: String.t()
  def touched_annotation, do: @touched

  @doc "A session's role's connection limit (D-171)."
  @spec connection_limit() :: pos_integer()
  def connection_limit, do: @connection_limit

  @doc """
  The session an `EhosSession`, as the API server returned it, asks for: `{:ok, session}`, or
  `{:error, message}` when a field is not one the operator writes into an object, a name or SQL.
  The kind's schema checks all of it too; the operator does not rely on that (D-55).
  """
  @spec from_object(map()) :: {:ok, t()} | {:error, String.t()}
  def from_object(%{"metadata" => %{"name" => name} = metadata, "spec" => spec})
      when is_map(spec) do
    with %{
           "application" => application,
           "environment" => environment,
           "level" => level,
           "role" => role,
           "verifier" => verifier,
           "end" => ends
         } <- spec,
         true <- Ehos.Cluster.session_role?(role),
         true <- name == object_name(role),
         true <- Ehos.Cluster.application_name?(application),
         true <- is_binary(environment) and environment =~ @environment,
         true <- level in ["read", "write"],
         true <- Ehos.Cluster.scram_verifier?(verifier),
         # RFC 3339 allows a lower-case t and z, which the API server's date-time check takes.
         {:ok, ends, _offset} <- DateTime.from_iso8601(upcased(ends)),
         {:ok, created, _offset} <- DateTime.from_iso8601(metadata["creationTimestamp"] || "") do
      {:ok,
       %__MODULE__{
         name: name,
         role: role,
         application: application,
         environment: environment,
         level: String.to_existing_atom(level),
         verifier: verifier,
         end: ends,
         created: created
       }}
    else
      _invalid ->
        {:error,
         "The session names no valid application, environment, level, role, verifier or end."}
    end
  end

  def from_object(_object), do: {:error, "The session has no spec."}

  defp upcased(time) when is_binary(time), do: String.upcase(time)
  defp upcased(_time), do: ""

  @doc """
  Whether `session` ends within `ceiling` seconds of its creation: the installation's
  `dataAccess.maxSessionTtl` (D-116).
  """
  @spec within?(t(), pos_integer()) :: boolean()
  def within?(%__MODULE__{end: ends, created: created}, ceiling),
    do: DateTime.diff(ends, created) <= ceiling

  @doc """
  The name of the `EhosSession`, and of its role's `DatabaseRole`, for `role`: its name with `-`
  for `_`.

      iex> Ehos.Operator.Session.object_name("ehos_s_k3v9q0w2m7d1x8c4b6na")
      "ehos-s-k3v9q0w2m7d1x8c4b6na"
  """
  @spec object_name(String.t()) :: String.t()
  def object_name(role), do: String.replace(role, "_", "-")

  @doc """
  The name of a session's role's Secret in `ehos-data`, from its object's name: under the prefix
  every role's password has.

      iex> Ehos.Operator.Session.secret_name("ehos-s-k3v9q0w2m7d1x8c4b6na")
      "ehos-role-ehos-s-k3v9q0w2m7d1x8c4b6na"
  """
  @spec secret_name(String.t()) :: String.t()
  def secret_name(name), do: "ehos-role-" <> name

  @doc """
  The role's Secret in `ehos-data`: the role's name and the verifier, which CloudNativePG forwards
  unchanged, reloaded when it changes.
  """
  @spec secret(t(), Binding.t()) :: map()
  def secret(session, binding) do
    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "kubernetes.io/basic-auth",
      "metadata" => %{
        "name" => secret_name(session.name),
        "namespace" => @data,
        "labels" => Map.put(labels(session, binding), "cnpg.io/reload", "true")
      },
      "stringData" => %{"username" => session.role, "password" => session.verifier}
    }
  end

  @doc """
  The role, as a `DatabaseRole` in `ehos-data`: it signs in until the session's end, within
  `connection_limit/0`, as a member of the binding's group of the session's level and of nothing
  else, with no other attribute, and is dropped when its object goes.
  """
  @spec database_role(t(), Binding.t()) :: map()
  def database_role(session, binding) do
    %{
      "apiVersion" => @cnpg,
      "kind" => "DatabaseRole",
      "metadata" => %{
        "name" => session.name,
        "namespace" => @data,
        "labels" => labels(session, binding)
      },
      "spec" => %{
        "cluster" => %{"name" => binding.resource},
        "name" => session.role,
        "comment" =>
          "EHOS: a database session on #{binding.application} in #{binding.environment}, " <>
            "#{session.level}",
        "login" => true,
        "connectionLimit" => @connection_limit,
        "validUntil" => timestamp(session.end),
        "inRoles" => [Binding.role_name(binding, session.level)],
        "databaseRoleReclaimPolicy" => "delete",
        "passwordSecret" => %{"name" => secret_name(session.name)}
      }
    }
  end

  @doc """
  The changes that end `role`, a session's `DatabaseRole`, at `now`: no sign-in, no group, and
  `validUntil` that moment, or the one it had when that is earlier, which CloudNativePG applies
  before the operator deletes the object (D-171). The admission policy admits no later one.
  """
  @spec ending(map(), DateTime.t()) :: map()
  def ending(role, now) do
    until =
      case DateTime.from_iso8601(get_in(role, ["spec", "validUntil"]) || "") do
        {:ok, until, _offset} -> Enum.min([until, now], DateTime)
        {:error, _reason} -> now
      end

    %{"spec" => %{"login" => false, "inRoles" => [], "validUntil" => timestamp(until)}}
  end

  @doc """
  The change that moves `role`'s `validUntil` to `session`'s end, when the session ends earlier
  than the role does, or nil. The admission policy admits a live session's role no other change
  but its end (D-171).
  """
  @spec moved_end(map(), t()) :: map() | nil
  def moved_end(role, %__MODULE__{end: ends}) do
    ends = DateTime.truncate(ends, :second)

    with {:ok, until, _offset} <-
           DateTime.from_iso8601(get_in(role, ["spec", "validUntil"]) || ""),
         true <- DateTime.before?(ends, until) do
      %{"spec" => %{"validUntil" => timestamp(ends)}}
    else
      _same_later_or_none -> nil
    end
  end

  @doc "Whether a session's `DatabaseRole` is in its ended shape: no sign-in and no group."
  @spec ended?(map()) :: boolean()
  def ended?(%{"spec" => spec}),
    do: spec["login"] == false and (spec["inRoles"] || []) == []

  def ended?(_role), do: false

  @doc """
  Whether CloudNativePG has applied a `DatabaseRole` as its object is now: applied, for its
  current generation.
  """
  @spec applied?(map()) :: boolean()
  def applied?(%{"metadata" => metadata, "status" => %{"applied" => true} = status}),
    do: status["observedGeneration"] == metadata["generation"]

  def applied?(_role), do: false

  @doc """
  Whether CloudNativePG's status of a session's `DatabaseRole` says it could not read the role's
  Secret: the instance read it before CloudNativePG let the instance read it, and waits its
  reconciliation interval unless the object is touched (D-171).
  """
  @spec secret_unread?(map()) :: boolean()
  def secret_unread?(%{"status" => %{"applied" => false, "message" => message}})
      when is_binary(message),
      do: String.contains?(message, ~s(cannot get resource "secrets"))

  def secret_unread?(_role), do: false

  @doc "The objects' labels: the operator's, the session's, the schema's and the binding's."
  @spec labels(t(), Binding.t()) :: %{String.t() => String.t()}
  def labels(session, binding) do
    binding
    |> Binding.labels()
    |> Map.merge(%{@session_label => session.name, Ehos.Cluster.schema_label() => binding.schema})
  end

  defp timestamp(time),
    do: time |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end
