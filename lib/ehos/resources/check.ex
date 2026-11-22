defmodule Ehos.Resources.Check do
  @moduledoc """
  What the last check of a database outside the installation found, as the governance plane reads
  it from the resource's `EhosResource` (D-170): the operator's word, written once an hour and when
  the chart's entry changes.

  `state` is one of:

    * `:fit` — every line of the check of the entry as it is now passed;
    * `:not_fit` — a line failed, which `message` says, or the chart no longer lists the
      database;
    * `:not_checked` — there is no object yet, the check has not run, it has not run since the
      entry changed or since the object stopped agreeing with the register, or its last pass is
      more than three hours old;
    * `:unread` — the object cannot be read now.

  `gone` is true where the operator reports the database gone for good, as the chart marks it
  (D-192): it is then `:not_fit`, with the operator's message.

  Only `:fit` lets a deployment bound to the resource through (FM-28). `groups` holds each
  schema's group roles with their direct members, which only a person who may manage resources is
  shown (D-170): `without_members/1` takes them out for everyone else.
  """

  alias Ehos.Resources.Resource

  # Three of the operator's hourly checks (D-170).
  @stale_after 3 * 3_600

  @type state :: :fit | :not_fit | :not_checked | :unread

  @type line :: %{name: String.t(), passed: boolean(), message: String.t() | nil}

  @type member :: %{role: String.t(), admin: boolean(), inherit: boolean(), set: boolean()}

  @type group :: %{name: String.t(), members: non_neg_integer(), listed: [member()] | nil}

  @type t :: %__MODULE__{
          state: state(),
          message: String.t(),
          checked_at: DateTime.t() | nil,
          server_version: String.t() | nil,
          lines: [line()],
          groups: [group()],
          groups_omitted: non_neg_integer(),
          gone: boolean()
        }

  @enforce_keys [:state, :message]
  defstruct [
    :state,
    :message,
    :checked_at,
    :server_version,
    lines: [],
    groups: [],
    groups_omitted: 0,
    gone: false
  ]

  @doc """
  What `object`, the resource's `EhosResource` as the API server returned it, says of the check of
  `resource`. `{:error, :not_found}` is no object yet; another error is a read that failed.
  """
  @spec from_object(Resource.t(), {:ok, map()} | {:error, Ehos.Cluster.error()}, DateTime.t()) ::
          t()
  def from_object(resource, found, now \\ DateTime.utc_now())

  # #1691: a database the chart no longer lists takes no deployment, whatever its last check found
  # and also once the operator has deleted its object.
  def from_object(%Resource{listed: false, name: name}, _found, _now),
    do: %__MODULE__{
      state: :not_fit,
      message:
        "The chart no longer lists #{name}, so EHOS deploys nothing to it. The administrator of " <>
          "the installation lists it again under dataResources."
    }

  def from_object(%Resource{} = resource, {:ok, %{} = object}, now) do
    status = if is_map(object["status"]), do: object["status"], else: %{}
    checked_at = checked_at(status["checkedAt"])

    resource
    |> state(object, status)
    |> stale(checked_at, now)
    |> Map.merge(%{
      checked_at: checked_at,
      server_version: text(status["serverVersion"]),
      lines: list(status["checks"], &line/1),
      groups: list(status["groups"], &group/1),
      groups_omitted: count(status["groupsOmitted"])
    })
  end

  def from_object(%Resource{name: name}, {:error, :not_found}, _now),
    do: %__MODULE__{
      state: :not_checked,
      message:
        "The database #{name} has no EhosResource yet, so EHOS has not checked it. The chart " <>
          "writes one for each database it lists."
    }

  def from_object(%Resource{name: name}, {:error, reason}, _now),
    do: %__MODULE__{
      state: :unread,
      message:
        "EHOS cannot read the check of the database #{name} now: " <>
          Ehos.Cluster.describe(reason) <> "."
    }

  def from_object(%Resource{name: name}, {:ok, _not_an_object}, _now),
    do: %__MODULE__{
      state: :unread,
      message:
        "EHOS cannot read the check of the database #{name} now: the Kubernetes API answered " <>
          "something that is not an object."
    }

  @doc "The check without the groups' members, for a reader who may not manage resources (D-170)."
  @spec without_members(t()) :: t()
  def without_members(%__MODULE__{groups: groups} = check),
    do: %{check | groups: Enum.map(groups, &%{&1 | listed: nil})}

  # The object's spec must still be the database EHOS registered: one the register has moved, or
  # the chart not yet written again, reports on another database.
  defp state(resource, object, status) do
    condition = fit_condition(status)
    generation = get_in(object, ["metadata", "generation"])

    cond do
      not same_database?(resource, object["spec"]) ->
        %__MODULE__{
          state: :not_checked,
          message:
            "The EhosResource of #{resource.name} names another database than EHOS registered. " <>
              "The check runs once the chart writes it again."
        }

      match?(%{"status" => "False", "observedGeneration" => ^generation}, condition) and
          status["observedGeneration"] == generation ->
        %__MODULE__{
          state: :not_fit,
          message: text(condition["message"]) || "The check of #{resource.name} does not pass.",
          gone: condition["reason"] == "Gone"
        }

      # The status's own generation is the one the Job checked; the condition's, when it was written.
      match?(%{"status" => "True", "observedGeneration" => ^generation}, condition) and
          status["observedGeneration"] == generation ->
        %__MODULE__{state: :fit, message: "Every line of the check passed."}

      # A result of the entry before, which a check of the entry as it is now has not replaced.
      condition["status"] in ["True", "False"] ->
        %__MODULE__{
          state: :not_checked,
          message:
            "The entry of #{resource.name} changed, and its check has not run since. The " <>
              "operator checks it again soon."
        }

      true ->
        %__MODULE__{
          state: :not_checked,
          message:
            "EHOS has not checked #{resource.name} yet. The operator checks it when its entry " <>
              "changes, and every hour."
        }
    end
  end

  # A pass the operator has not renewed for three of its hourly checks: the database may have
  # changed since, and the operator may have stopped. One as far in the future is a clock or a
  # write gone wrong, and not trusted either.
  defp stale(%__MODULE__{state: :fit}, nil, _now), do: stale_check()

  defp stale(%__MODULE__{state: :fit} = check, %DateTime{} = checked_at, now) do
    if abs(DateTime.diff(now, checked_at)) > @stale_after, do: stale_check(), else: check
  end

  defp stale(check, _checked_at, _now), do: check

  defp stale_check,
    do: %__MODULE__{
      state: :not_checked,
      message:
        "The last check that passed is more than #{div(@stale_after, 3600)} hours away from " <>
          "now, or has no time. The operator checks every hour: the administrator of the installation looks at " <>
          "why it has not."
    }

  defp same_database?(%Resource{} = resource, %{} = spec) do
    spec["host"] == resource.host and spec["port"] == resource.port and
      spec["database"] == resource.database
  end

  defp same_database?(_resource, _spec), do: false

  defp fit_condition(%{"conditions" => conditions}) when is_list(conditions),
    do: Enum.find(conditions, %{}, &(is_map(&1) and &1["type"] == "Fit"))

  defp fit_condition(_status), do: %{}

  defp checked_at(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, datetime, _offset} -> DateTime.truncate(datetime, :second)
      {:error, _reason} -> nil
    end
  end

  defp checked_at(_at), do: nil

  defp line(%{"name" => name, "passed" => passed} = line)
       when is_binary(name) and is_boolean(passed),
       do: %{name: name, passed: passed, message: text(line["message"])}

  defp line(_other), do: nil

  defp group(%{"name" => name} = group) when is_binary(name),
    do: %{name: name, members: count(group["members"]), listed: list(group["listed"], &member/1)}

  defp group(_other), do: nil

  defp member(%{"role" => role} = member) when is_binary(role) do
    %{
      role: role,
      admin: member["admin"] == true,
      inherit: member["inherit"] == true,
      set: member["set"] == true
    }
  end

  defp member(_other), do: nil

  # What the object holds is the operator's word, read past what is not of its shape.
  defp list(items, read) when is_list(items),
    do: items |> Enum.map(read) |> Enum.reject(&is_nil/1)

  defp list(_items, _read), do: []

  defp count(n) when is_integer(n) and n >= 0, do: n
  defp count(_n), do: 0

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: nil
end
