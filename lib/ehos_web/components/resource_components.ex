defmodule EhosWeb.ResourceComponents do
  @moduledoc """
  Says what a resource is where the console shows or binds one (D-54, D-170): its provider in
  words, the state of the last check of a database outside the installation, and the sentence that
  EHOS opens no data session there, which a person reads before they bind one and where data roles
  are bound.
  """

  use EhosWeb, :html

  alias Ehos.Resources.{Check, Resource}

  @doc "Where a resource is, in words: in the installation, or outside it."
  @spec provider(Resource.t() | String.t()) :: String.t()
  def provider(%Resource{provider: provider}), do: provider(provider)
  def provider("external"), do: "Outside the installation"
  def provider(_cloudnativepg), do: "In the installation"

  @doc "A resource as a chooser says it: its name and where it is, so nobody binds by name alone."
  @spec label(Resource.t()) :: String.t()
  def label(%Resource{} = resource),
    do: "#{resource.name} (#{String.downcase(provider(resource))})"

  @doc "A resource as a chooser offers it: its `label/1`, and its id as the value."
  @spec option(Resource.t()) :: {String.t(), String.t()}
  def option(%Resource{} = resource), do: {label(resource), resource.id}

  @doc "Whether a database is outside the installation."
  @spec outside?(Resource.t() | nil) :: boolean()
  def outside?(%Resource{provider: "external"}), do: true
  def outside?(_resource), do: false

  @doc "Where a database outside the installation is: `host:port/database`; nil for an instance."
  @spec address(Resource.t()) :: String.t() | nil
  def address(%Resource{provider: "external"} = resource),
    do: "#{resource.host}:#{resource.port}/#{resource.database}"

  def address(%Resource{}), do: nil

  @doc "What a check's state says, in words."
  @spec state(Check.state()) :: String.t()
  def state(:fit), do: "Passes"
  def state(:not_fit), do: "Does not pass"
  def state(:not_checked), do: "Not checked yet"
  def state(:unread), do: "Cannot be read now"

  attr :check, Check, required: true
  attr :rest, :global

  @doc """
  The state of a check as a badge: in the error colour when it does not pass or is unread, and
  "Gone" where the installation's values mark the database gone for good (D-192).
  """
  @spec check_badge(map()) :: Phoenix.LiveView.Rendered.t()
  def check_badge(assigns) do
    ~H"""
    <.badge kind={if(@check.state in [:not_fit, :unread], do: :error, else: :neutral)} {@rest}>
      {if(@check.gone, do: "Gone", else: state(@check.state))}
    </.badge>
    """
  end

  @doc "A line of the check, by its name, as a person reads it."
  @spec line(String.t()) :: String.t()
  def line("reachable"), do: "The server answers"
  def line("certificate"), do: "Its certificate verifies"
  def line("channelBinding"), do: "The sign-in is bound to TLS"
  def line("signIn"), do: "The managing role signs in"
  def line("tlsRequired"), do: "The server requires TLS"
  def line("version"), do: "PostgreSQL version"
  def line("superuser"), do: "The managing role is no superuser"
  def line("createDatabase"), do: "The managing role cannot create databases"
  def line("createRole"), do: "The managing role can create roles"
  def line("replication"), do: "The managing role cannot replicate"
  def line("bypassRls"), do: "The managing role cannot bypass row security"
  def line("grantConnect"), do: "The managing role can grant CONNECT"
  def line("memberships"), do: "The managing role holds no other role"
  def line("publicDatabase"), do: "PUBLIC cannot create in the database"
  def line("publicConnect"), do: "PUBLIC cannot connect to any database"
  def line("administratorRole"), do: "The administrator's role"
  def line("overlap"), do: "The address ranges are outside the cluster"
  def line(name), do: name

  attr :id, :string, required: true
  attr :resources, :list, default: [], doc: "the resources it is about, to name them"
  attr :environments, :list, default: [], doc: "the environments bound to one, by name"
  attr :class, :any, default: nil

  @doc """
  What changes on a database outside the installation (D-170): EHOS opens no data session there,
  and a role binding of the data roles opens nothing and takes nothing away.
  """
  @spec outside_notice(map()) :: Phoenix.LiveView.Rendered.t()
  def outside_notice(assigns) do
    ~H"""
    <.notice id={@id} class={@class}>
      <p>
        <span :if={@resources != []}>
          <span class="font-mono">{Enum.map_join(@resources, ", ", & &1.name)}</span>
          {if(length(@resources) == 1, do: "is a database", else: "are databases")} outside the installation.
        </span>
        <span :if={@environments != []}>
          <span class="font-mono">{Enum.join(@environments, ", ")}</span>
          {if(length(@environments) == 1, do: "uses", else: "use")} a database outside the installation.
        </span>
        EHOS opens no data session on a database outside the installation. A role binding of a
        role that grants ehos.data.read or ehos.data.write gives no way to its data there, and
        removing one takes nothing away. The administrator of the database decides who reaches its data, through its
        provider.
      </p>
    </.notice>
    """
  end
end
