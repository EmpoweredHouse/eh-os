defmodule Ehos.TemplateEntries.Decision do
  @moduledoc false

  # How a change to what an environment template holds for an application is decided and recorded,
  # for its role entries and standing people agreement (D-161) and its service entries (D-188): the
  # capability asked before the decision and again under D-47's lock in it, each refusal recorded
  # up to D-169's bound, and what the caller sent kept as the record keeps it (D-46).

  import Ecto.Query, warn: false

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments.{Template, Templates}
  alias Ehos.Repo

  # D-47: whoever decides keeps their own role bindings while their authority is relied on, so the
  # decision asks again what `may_decide/5` asked before it, under the lock. A capability lost
  # between the two is recorded as missing, as a refused read is, and told as `:forbidden`. Any
  # other refusal inside it counts against the bound of a refusal in a decision, apart from the
  # bound of a missing capability, so that cheap refusals here hide no missing capability (D-169).
  @spec decide(Scope.t() | nil, String.t(), keyword(), (-> term())) :: term()
  def decide(scope, action, entry, decided) do
    locked = fn ->
      :ok = Authority.lock_bindings(:shared)
      decided.()
    end

    scope
    |> Audit.decide(action, entry, locked, bounded: true)
    |> told()
  end

  @spec may(Scope.t() | nil, String.t(), Authority.scope(), String.t(), map()) ::
          :ok | {:error, :forbidden}
  def may(scope, capability, at, action, given) do
    if Authority.allowed?(principal(scope), capability, at) do
      :ok
    else
      refused(scope, action, capability: capability, scope: at, details: given)
    end
  end

  # The capability, asked before the decision as `allowed/3` asks it in it, so that a caller
  # looping on a change it may not make is bounded as a refused read is.
  @spec may_decide(Scope.t() | nil, String.t(), Authority.scope(), String.t(), keyword()) ::
          :ok | {:error, atom()}
  def may_decide(scope, capability, at, action, entry) do
    case allowed(scope, capability, at) do
      {:ok, _setter} -> :ok
      {:error, reason} -> refused(scope, action, reason, entry)
    end
  end

  @spec refused(Scope.t() | nil, String.t(), keyword()) :: {:error, atom()}
  def refused(scope, action, entry), do: refused(scope, action, :missing_capability, entry)

  # D-145, D-169: a caller looping on what it may not read or change is refused all the same,
  # unrecorded past its bound, so it cannot fill the record.
  @spec refused(Scope.t() | nil, String.t(), atom(), keyword()) :: {:error, atom()}
  def refused(scope, action, reason, entry) do
    _recorded =
      Audit.recordable_refusal?(scope, action, :capability) and
        Audit.refused(scope, action, reason, entry)

    {:error, told_reason(reason)}
  end

  # D-161, rule 2, and D-188, rule 2: a person sets each, never an agent, since the person's
  # authority is what is checked again when an environment takes it.
  @spec allowed(Scope.t() | nil, String.t(), Authority.scope()) ::
          {:ok, Person.t()} | {:error, :missing_capability | :not_a_person}
  def allowed(%Scope{person: %Person{} = person}, capability, at) do
    if Authority.allowed?(person, capability, at),
      do: {:ok, person},
      else: {:error, :missing_capability}
  end

  # An agent is told it is no person only where it holds the capability, so the answer tells it
  # nothing of whether an application of the name it sent exists (#1689).
  def allowed(%Scope{person: %{} = principal}, capability, at) do
    if Authority.allowed?(principal, capability, at),
      do: {:error, :not_a_person},
      else: {:error, :missing_capability}
  end

  def allowed(_scope, _capability, _at), do: {:error, :missing_capability}

  @spec principal(Scope.t() | nil) :: term()
  def principal(%Scope{person: person}), do: person
  def principal(_scope), do: nil

  # Held until the decision commits, as `Ehos.Environments.Templates` locks it: a removal waits for
  # the entry, and a count is the template's own.
  @spec lock_template(Template.t()) :: {:ok, Template.t()} | {:error, :not_found}
  def lock_template(%Template{id: id}) do
    case Repo.one(from t in Templates.current(), where: t.id == ^id, lock: "FOR UPDATE") do
      nil -> {:error, :not_found}
      locked -> {:ok, locked}
    end
  end

  @spec template_named(String.t()) :: Template.t() | nil
  def template_named(name), do: Repo.one(from t in Templates.current(), where: t.name == ^name)

  # Only the text form: Ecto.UUID.cast/1 also takes any 16 bytes as a UUID's raw form.
  @spec uuid?(term()) :: boolean()
  def uuid?(id),
    do: is_binary(id) and byte_size(id) == 36 and match?({:ok, _}, Ecto.UUID.cast(id))

  # What the caller sent, as the record keeps it (D-46).
  @spec given(map()) :: map()
  def given(given) do
    given
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new(fn {key, value} -> {key, Audit.given(value)} end)
  end

  defp told({:error, reason}), do: {:error, told_reason(reason)}
  defp told(result), do: result

  defp told_reason(:missing_capability), do: :forbidden
  defp told_reason(reason), do: reason
end
