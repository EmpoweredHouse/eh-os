defmodule Ehos.Audit do
  @moduledoc """
  The record of every decision the platform makes, allowed or refused (D-24, D-39, FM-21).

  A context function that decides wraps its decision in `decide/4`:

      Audit.decide(scope, "role_binding.bind", [capability: "ehos.role_binding.manage"], fn ->
        with :ok <- check(...) do
          binding = Repo.insert!(...)
          {:ok, binding, scope: {:application, a, e}, subject_id: principal_id}
        end
      end)

  An allowed decision's row is inserted in the transaction that makes the change, so the two
  commit together or not at all. A refused one is inserted after that transaction has ended,
  because a refusal may roll back everything else: the last administrator is refused inside a
  transaction. `refused/4` records a refusal that was decided without a transaction, such as a
  console page opened without its capability.

  An action is named from `actions/0`, as a capability is from `Ehos.Authority.catalogue/0`.
  Reading the record needs `ehos.audit.read`, and shows the scopes where it is held.
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts
  alias Ehos.Accounts.{Principal, Scope}
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Environments.Environment
  alias Ehos.Repo

  @actions %{
    "session.sign_in" => "Sign in to the console",
    "session.link_request" => "Ask for a sign-in link",
    "api.call" => "Call EHOS's API with a verified credential",
    "page.open" => "Open a console page that needs a capability",
    "person.email_change_request" => "Ask to change one's own email address",
    "person.email_change" => "Change one's own email address with the link mailed for it",
    "person.password_change" => "Change one's own password",
    "person.invite" => "Invite a person",
    "person.disable" => "Disable a person",
    "person.enable" => "Re-enable a person",
    "agent.create" => "Create an agent",
    "role_binding.bind" => "Bind a role",
    "role_binding.unbind" => "Remove a role binding",
    "manifest.submit" => "Submit an application manifest",
    "manifest.review" => "Review what activating a manifest version would change",
    "manifest.activate" => "Activate a manifest version in an environment",
    "environment.create" => "Create an environment",
    "credential.issue" => "Issue a credential"
  }

  @read "ehos.audit.read"

  # A row keeps at most this many reasons a document was refused.
  @max_refusals 20

  # D-49: and at most this many bytes of any string in `details`, which can hold whatever a
  # document or a form sent.
  @max_string_bytes 512
  @half div(@max_string_bytes - byte_size("…"), 2)
  @window @half + 3

  @type action :: String.t()

  @typedoc """
  What a row says beyond who, what and the outcome: the capability checked, the scope decided on,
  the principal it was about, and anything else as `details`.
  """
  @type entry :: [
          capability: String.t(),
          scope: Authority.scope(),
          subject_id: Ecto.UUID.t() | nil,
          details: map()
        ]

  @doc "The actions the record names, each with what it is."
  @spec actions() :: %{action() => String.t()}
  def actions, do: @actions

  @doc """
  Runs `decide`, a decision, and records it.

  `decide` returns `{:ok, value, entry}`, whose entry is merged into `entry` for the allowed row,
  or `{:error, reason}`, or `{:error, reason, entry}` when the refusal learned something worth
  recording, such as the scope of the binding it refused to remove. The result is `{:ok, value}`
  or `{:error, reason}`.
  """
  @spec decide(
          Scope.t() | nil,
          action(),
          entry(),
          (-> {:ok, value, entry()} | {:error, term()} | {:error, term(), entry()})
        ) :: {:ok, value} | {:error, term()}
        when value: term()
  def decide(scope, action, entry, decide) when is_function(decide, 0) do
    action = action!(action)

    result =
      Repo.transact(fn ->
        case decide.() do
          {:ok, value, more} ->
            insert!(row(scope, action, :allowed, nil, merge(entry, more)))
            {:ok, value}

          {:error, reason, more} ->
            {:error, {:refused, reason, more}}

          {:error, reason} ->
            {:error, {:refused, reason, []}}
        end
      end)

    case result do
      {:ok, value} ->
        {:ok, value}

      {:error, {:refused, reason, more}} ->
        _ = refused(scope, action, reason, merge(entry, more))
        {:error, reason}

      # A transaction inside `decide` rolled back and `decide` went on: nothing was changed.
      {:error, reason} ->
        _ = refused(scope, action, reason, entry)
        {:error, reason}
    end
  end

  @doc """
  Records an allowed decision that another one made: the first administrator's binding, which the
  release command's invitation makes. Call it inside the transaction that makes the change.
  """
  @spec allowed!(Scope.t() | nil, action(), entry()) :: Event.t()
  def allowed!(scope, action, entry),
    do: insert!(row(scope, action!(action), :allowed, nil, entry))

  @doc """
  Records a refusal decided outside a transaction, or after one has rolled back.

  A scope or subject that names nothing, as a console's input can, is kept in `details` instead of
  the columns that refer to it.
  """
  @spec refused(Scope.t() | nil, action(), term(), entry()) :: Event.t()
  def refused(scope, action, reason, entry \\ []) do
    {reason, details} = reason(reason)
    entry = Keyword.update(entry, :details, details, &Map.merge(&1, details))

    scope
    |> row(action!(action), :refused, reason, entry)
    |> existing_references()
    |> insert!()
  end

  # What the decision learned is added to what the caller knew; their details are merged.
  defp merge(entry, more) do
    Keyword.merge(entry, more, fn
      :details, known, learned -> Map.merge(known, learned)
      _key, _known, learned -> learned
    end)
  end

  defp action!(action) when is_map_key(@actions, action), do: action

  defp action!(action),
    do: raise(ArgumentError, "#{inspect(action)} is not an action of the audit record")

  defp reason(reason) when is_atom(reason), do: {Atom.to_string(reason), %{}}

  defp reason(%Ecto.Changeset{} = changeset),
    do: {"invalid", %{"invalid" => changeset.errors |> Keyword.keys() |> Enum.map(&to_string/1)}}

  defp reason(refusals) when is_list(refusals),
    do: {"invalid", %{"refusals" => Enum.take(refusals, @max_refusals)}}

  defp row(scope, action, outcome, reason, entry) do
    {application_id, environment_id} = ids(Keyword.get(entry, :scope, :platform))

    %Event{
      actor_id: scope && scope.person && scope.person.id,
      via: (scope && scope.via) || :console,
      action: action,
      capability: Keyword.get(entry, :capability),
      outcome: outcome,
      reason: reason,
      application_id: application_id,
      environment_id: environment_id,
      subject_id: Keyword.get(entry, :subject_id),
      details: entry |> Keyword.get(:details, %{}) |> bounded()
    }
  end

  # D-49: every string a row keeps is valid UTF-8 without NUL, which jsonb refuses, and at most
  # @max_string_bytes long, so the row can always be written and is never large. Keys are the
  # code's own, or names a manifest was validated with, and are left as they are.
  defp bounded(%{} = map) when not is_struct(map),
    do: Map.new(map, fn {key, value} -> {key, bounded(value)} end)

  defp bounded(list) when is_list(list), do: Enum.map(list, &bounded/1)

  # A short string is cleaned whole. Of a long one, only a window at each end is read and
  # cleaned, so an 8 MB string costs no more than a short one.
  defp bounded(string) when is_binary(string) and byte_size(string) <= @max_string_bytes,
    do: string |> clean() |> cut()

  defp bounded(string) when is_binary(string) do
    size = byte_size(string)
    head = string |> binary_part(0, @window) |> clean() |> leading(@half)
    tail = string |> binary_part(size - @window, @window) |> clean() |> trailing(@half)
    head <> "…" <> tail
  end

  defp bounded(other), do: other

  # Bytes that are not UTF-8, and NUL, become U+FFFD, which is never shorter than what it replaces.
  defp clean(string),
    do: string |> String.replace_invalid("\uFFFD") |> String.replace(<<0>>, "\uFFFD")

  # A long string keeps its start and its end, where a reason says which field and why.
  defp cut(string) when byte_size(string) <= @max_string_bytes, do: string
  defp cut(string), do: leading(string, @half) <> "…" <> trailing(string, @half)

  # The longest start, or end, of a valid string that is at most `bytes` long, in whole code
  # points. A window is read three bytes wider than it keeps, so a code point the window splits,
  # which cleaning makes U+FFFD, lies beyond what is kept.
  defp leading(string, bytes) when byte_size(string) <= bytes, do: string
  defp leading(string, bytes), do: string |> binary_part(0, bytes) |> String.replace_invalid("")

  defp trailing(string, bytes) when byte_size(string) <= bytes, do: string

  defp trailing(string, bytes),
    do: string |> binary_part(byte_size(string) - bytes, bytes) |> String.replace_invalid("")

  defp ids({:application, application_id, environment_id}), do: {application_id, environment_id}
  defp ids({:application, application_id}), do: {application_id, nil}
  defp ids(_platform), do: {nil, nil}

  defp existing_references(%Event{} = event) do
    application_id = existing(Application, event.application_id)
    environment_id = application_id && existing(Environment, event.environment_id)
    subject_id = existing(Principal, event.subject_id)

    attempted =
      for {key, given, kept} <- [
            {"application_id", event.application_id, application_id},
            {"environment_id", event.environment_id, environment_id},
            {"subject_id", event.subject_id, subject_id}
          ],
          given != kept,
          into: %{},
          do: {key, attempted(given)}

    details =
      if attempted == %{}, do: event.details, else: Map.put(event.details, "attempted", attempted)

    %{
      event
      | application_id: application_id,
        environment_id: environment_id,
        subject_id: subject_id,
        details: details
    }
  end

  # What the caller sent is kept only as far as an id would go: it can be anything a form sent.
  # Cut by code points, since one grapheme can hold any number of them: at most 256 bytes.
  defp attempted(given) do
    given
    |> inspect(printable_limit: 64, limit: 4)
    |> String.codepoints()
    |> Enum.take(64)
    |> Enum.join()
  end

  defp existing(_schema, nil), do: nil

  defp existing(schema, id) when is_binary(id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         true <- Repo.exists?(from r in schema, where: r.id == ^id) do
      id
    else
      _ -> nil
    end
  end

  defp existing(_schema, _id), do: nil

  defp insert!(%Event{} = event), do: Repo.insert!(event)

  ## Reading

  @typedoc "A row as the record's screen shows it."
  @type listed :: %{event: Event.t(), actor: String.t() | nil, subject: String.t() | nil}

  @doc """
  The newest rows inside the scopes where the caller holds `ehos.audit.read`, at most `limit`.
  Rows without an application, such as people's and sign-ins, belong to the whole platform.
  """
  @spec list_events(Scope.t() | nil, keyword()) :: {:ok, [listed()]} | {:error, :forbidden}
  def list_events(scope, opts \\ []) do
    case Authority.scopes(scope && scope.person, @read) do
      [] ->
        {:error, :forbidden}

      held ->
        within = Enum.reduce(held, dynamic(false), &dynamic([e], ^&2 or ^inside(&1)))

        events =
          Repo.all(
            from e in Event,
              where: ^within,
              order_by: [desc: e.occurred_at, desc: e.id],
              limit: ^Keyword.get(opts, :limit, 200),
              preload: [:application, :environment]
          )

        labels =
          events
          |> Enum.flat_map(&[&1.actor_id, &1.subject_id])
          |> Enum.reject(&is_nil/1)
          |> Accounts.principal_labels()

        {:ok,
         for event <- events do
           %{
             event: event,
             actor: label(labels, event.actor_id),
             subject: label(labels, event.subject_id)
           }
         end}
    end
  end

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  defp inside(:platform), do: dynamic(true)

  defp inside({:application, application_id}),
    do: dynamic([e], e.application_id == ^application_id)

  defp inside({:application, application_id, environment_id}),
    do:
      dynamic(
        [e],
        e.application_id == ^application_id and e.environment_id == ^environment_id
      )
end
