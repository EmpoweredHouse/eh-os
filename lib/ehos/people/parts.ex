defmodule Ehos.People.Parts do
  @moduledoc """
  The two parts of what an application asks of the company's people, and of what a people manager
  agrees to (D-259):

  - `list`, whose people it lists: `:company`, everyone, which includes the other; or
    `:application`, only the people with a role in the application, in that environment;
  - `checks_capabilities`, whether it may check which capabilities of its own people hold there.

  Each is asked, agreed and compared apart from the other. `Ehos.People.Agreements` decides with
  them; nothing here reads the database.
  """

  alias Ehos.Applications.EhosYaml

  @enforce_keys [:list, :checks_capabilities]
  defstruct @enforce_keys

  @type t :: %__MODULE__{list: whose(), checks_capabilities: boolean()}

  @typedoc "Whose people an application lists."
  @type whose :: :company | :application

  @typedoc "One of the parts, by the name `ehos.yaml/v9` and EHOS's API give it."
  @type name :: :list | :capabilities

  @doc "Everyone in the company, with no check: what `people: read` asks (`ehos.yaml/v3` to `v8`)."
  @spec company() :: t()
  def company, do: %__MODULE__{list: :company, checks_capabilities: false}

  @doc "Every combination of the two parts, from the least to the most."
  @spec all() :: [t()]
  def all do
    for list <- [:application, :company], check <- [false, true] do
      %__MODULE__{list: list, checks_capabilities: check}
    end
  end

  @doc "The two parts kept on an agreement, an environment's or an environment template's."
  @spec of(%{
          :list => :company | :application,
          :checks_capabilities => boolean(),
          optional(atom()) => term()
        }) :: t()
  def of(%{list: list, checks_capabilities: check}),
    do: %__MODULE__{list: list, checks_capabilities: check}

  @doc "What `needs.people` of an `ehos.yaml` asks, or nil when it asks nothing of the people."
  @spec of_needs(:read | EhosYaml.People.t() | nil) :: t() | nil
  def of_needs(nil), do: nil
  def of_needs(:read), do: company()

  def of_needs(%EhosYaml.People{list: list, capabilities: capabilities}),
    do: %__MODULE__{list: list, checks_capabilities: capabilities == :check}

  @doc """
  The parts a person's request names, as `ehos.yaml/v9` writes them: `"list"`, `"company"` or
  `"application"`, and `"capabilities"`, `"check"`, left out or null for no check. Nil when it
  names neither, as an `ehosctl` older than the parts sends it. Anything else is `:invalid`, a key
  of another name included: a misspelt part must not read as a request that names none, which can
  agree to the whole company.
  """
  @spec named(map()) :: {:ok, t() | nil} | {:error, :invalid}
  def named(named) when named == %{}, do: {:ok, nil}

  def named(%{"list" => list} = named) do
    with [] <- Map.keys(named) -- ["list", "capabilities"],
         {:ok, list} <- list(list),
         {:ok, check} <- check(named["capabilities"]) do
      {:ok, %__MODULE__{list: list, checks_capabilities: check}}
    else
      _other -> {:error, :invalid}
    end
  end

  def named(%{}), do: {:error, :invalid}

  defp list("company"), do: {:ok, :company}
  defp list("application"), do: {:ok, :application}
  defp list(_other), do: :error

  defp check(nil), do: {:ok, false}
  defp check("check"), do: {:ok, true}
  defp check(_other), do: :error

  @doc "For each part, the lower of the two."
  @spec lower(t(), t()) :: t()
  def lower(%__MODULE__{} = one, %__MODULE__{} = other) do
    %__MODULE__{
      list: if(one.list == :company, do: other.list, else: one.list),
      checks_capabilities: one.checks_capabilities and other.checks_capabilities
    }
  end

  @doc "For each part, the wider of the two."
  @spec widest(t(), t()) :: t()
  def widest(%__MODULE__{} = one, %__MODULE__{} = other) do
    %__MODULE__{
      list: if(one.list == :application, do: other.list, else: one.list),
      checks_capabilities: one.checks_capabilities or other.checks_capabilities
    }
  end

  @doc "Whether neither of `parts` is wider than in `bound`."
  @spec within?(t(), t()) :: boolean()
  def within?(%__MODULE__{} = parts, %__MODULE__{} = bound), do: lower(parts, bound) == parts

  @doc "Which of `parts` are wider than in `before`: each one there is, when `before` is nil."
  @spec added(t(), t() | nil) :: [name()]
  def added(%__MODULE__{checks_capabilities: check}, nil),
    do: if(check, do: [:list, :capabilities], else: [:list])

  def added(%__MODULE__{} = parts, %__MODULE__{} = before) do
    list = if parts.list == :company and before.list == :application, do: [:list], else: []

    if parts.checks_capabilities and not before.checks_capabilities,
      do: list ++ [:capabilities],
      else: list
  end

  @doc "The parts as EHOS's API answers them: `capabilities` is `:check`, or nil for no check."
  @spec to_map(t()) :: %{list: :company | :application, capabilities: :check | nil}
  def to_map(%__MODULE__{list: list, checks_capabilities: check}),
    do: %{list: list, capabilities: if(check, do: :check)}

  @doc """
  The parts as the audit record keeps them, by the names of `to_map/1`; none for nil. Given what
  `named/1` answered, the parts a request named, and none when it named none or no such parts.
  """
  @spec details(t() | nil | {:ok, t() | nil} | {:error, :invalid}) ::
          %{optional(String.t()) => String.t() | nil}
  def details(nil), do: %{}
  def details({:error, :invalid}), do: %{}
  def details({:ok, parts}), do: details(parts)

  def details(%__MODULE__{list: list, checks_capabilities: check}),
    do: %{"list" => Atom.to_string(list), "capabilities" => if(check, do: "check")}
end
