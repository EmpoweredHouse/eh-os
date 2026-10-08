defmodule Ehos.Dev.Server.Provider do
  @moduledoc """
  What `Ehos.Dev.Server` needs to know about the cloud an installation's server is on (D-83): its
  OpenTofu module, the module's variables and where their credentials come from, the server's
  resource address, and how the provider says it has no capacity and shows a new server's host
  keys. Everything else, the cloud-init document, the state, the tunnel and the install above
  it, is the same on every provider.

  The credentials stay where the provider's own tools keep them: `~/.oci/config` for Oracle, an
  AWS profile in `~/.aws`, and Google's Application Default Credentials. None is written to the
  installation's variables.
  """

  @providers %{"oci" => :oci, "aws" => :aws, "gcp" => :gcp}

  @typedoc "A provider an installation's server can be on."
  @type t :: :oci | :aws | :gcp

  @typedoc """
  A variable `up` wrote before, read with its default, so running it again without an option
  keeps what the server was made with.
  """
  @type previous :: (String.t(), term() -> term())

  @doc "The providers' names, as `--provider` takes them."
  @spec names() :: [String.t()]
  def names, do: @providers |> Map.keys() |> Enum.sort()

  @doc """
  The provider a name gives.

      iex> Ehos.Dev.Server.Provider.parse("aws")
      {:ok, :aws}
  """
  @spec parse(term()) :: {:ok, t()} | {:error, String.t()}
  def parse(name) do
    case Map.fetch(@providers, name) do
      {:ok, provider} ->
        {:ok, provider}

      :error ->
        {:error, "The provider is one of #{Enum.join(names(), ", ")}, not #{inspect(name)}"}
    end
  end

  @doc "The provider's name, as `parse/1` reads it."
  @spec name(t()) :: String.t()
  def name(provider), do: Atom.to_string(provider)

  @doc "The provider's OpenTofu module, from the repository's root."
  @spec module(t()) :: String.t()
  def module(provider), do: "deploy/tofu/#{name(provider)}"

  @doc "The server's resource address in the provider's module."
  @spec instance(t()) :: String.t()
  def instance(:oci), do: "oci_core_instance.server"
  def instance(:aws), do: "aws_instance.server"
  def instance(:gcp), do: "google_compute_instance.server"

  @doc """
  Where an operator compares the host keys `up` trusted on first contact: cloud-init writes their
  fingerprints to the instance's console output, which no one between the workstation and the
  server can change.
  """
  @spec console(t()) :: String.t()
  def console(:oci), do: "the console history of the instance in Oracle's console"

  def console(:aws),
    do: "the instance's system log in AWS's console (Actions, Monitor and troubleshoot)"

  def console(:gcp), do: "the serial port output of the instance in Google Cloud's console"

  @doc """
  What to try when the provider had no machine of that shape in that zone, or `""` when the output
  says nothing of the kind.
  """
  @spec capacity_hint(t(), String.t()) :: String.t()
  def capacity_hint(:oci, output) do
    if output =~ "Out of host capacity",
      do:
        "\nOracle has no Ampere capacity there now: run it again later, or, where the region " <>
          "has more than one availability domain, with another --availability-domain (from 0)",
      else: ""
  end

  def capacity_hint(provider, output) when provider in [:aws, :gcp] do
    if output =~ ~r/InsufficientInstanceCapacity|ZONE_RESOURCE_POOL_EXHAUSTED/,
      do:
        "\nThe provider has no machine of that type in that zone now: run it again later, or " <>
          "with another --availability-domain (from 0), which picks another of the region's zones",
      else: ""
  end

  @doc """
  The module's variables that depend on the provider, from `opts`, the environment, the
  provider's own configuration, and what `up` wrote before.

  ## Options

    * `:oci_config` and `:oci_profile` — Oracle's configuration file and profile, which name the
      tenancy and region. Default to `~/.oci/config` and `DEFAULT`.
    * `:aws_profile` — the AWS profile, from `~/.aws`. Defaults to the one used before, then
      `AWS_PROFILE`, then `default`: an `AWS_PROFILE` set later in a shell does not move an
      installation to another account.
    * `:gcp_project` — the GCP project. Defaults to the one used before, then
      `GOOGLE_CLOUD_PROJECT`.
    * `:region` — on AWS and GCP. Defaults to the one used before, then `eu-central-1` or
      `europe-west3` (D-83). On Oracle the region is the profile's.
    * `:env` — reads an environment variable, for tests. Defaults to `System.get_env/1`.
  """
  @spec variables(t(), keyword(), previous()) :: {:ok, map()} | {:error, String.t()}
  def variables(:oci, opts, _previous) do
    path = opts |> Keyword.get(:oci_config, "~/.oci/config") |> Path.expand()
    profile = Keyword.get(opts, :oci_profile, "DEFAULT")

    if opts[:region],
      do:
        {:error, "On Oracle the region is the profile's, in #{path}; --region is for AWS and GCP"},
      else: oci_variables(path, profile)
  end

  def variables(:aws, opts, previous) do
    env = Keyword.get(opts, :env, &System.get_env/1)

    profile =
      opts[:aws_profile] || previous.("aws_profile", nil) || present(env.("AWS_PROFILE")) ||
        "default"

    {:ok,
     %{
       region: opts[:region] || previous.("region", "eu-central-1"),
       aws_profile: profile
     }}
  end

  def variables(:gcp, opts, previous) do
    env = Keyword.get(opts, :env, &System.get_env/1)

    case opts[:gcp_project] || previous.("project", nil) ||
           present(env.("GOOGLE_CLOUD_PROJECT")) do
      nil ->
        {:error,
         "Name the GCP project with --gcp-project, and sign in with " <>
           "`gcloud auth application-default login` (D-83)"}

      project ->
        {:ok, %{project: project, region: opts[:region] || previous.("region", "europe-west3")}}
    end
  end

  # The path is the operator's own option or their home directory, in a Mix task they run.
  # sobelow_skip ["Traversal.FileModule"]
  defp oci_variables(path, profile) do
    case File.read(path) do
      {:ok, contents} ->
        with {:ok, oci} <- parse_oci_config(contents, profile),
             do: {:ok, %{tenancy_ocid: oci.tenancy, region: oci.region, oci_profile: profile}}

      {:error, _reason} ->
        {:error, "#{path} is missing. Create an API key in Oracle Cloud's console (D-77)"}
    end
  end

  @doc """
  What makes a server this one and not another, from the module's variables: the provider, the
  account and the region. A plan with another of any of them would refresh the state against a
  place where nothing of the installation is, drop every resource from it, and make them all
  again, leaving the first server running where no command reaches it; so `up` keeps an
  installation in its place.
  """
  @spec place(t(), map()) :: %{String.t() => String.t()}
  def place(provider, vars) do
    vars = Map.new(vars, fn {key, value} -> {to_string(key), value} end)
    keys = %{oci: ~w(tenancy_ocid region), aws: ~w(aws_profile region), gcp: ~w(project region)}

    vars |> Map.take(keys[provider]) |> Map.put("provider", name(provider))
  end

  @doc """
  The environment OpenTofu runs in, beyond the operator's: on AWS, static keys an operator may
  have exported for something else are taken out, so the profile the installation was made with
  is the only credential (D-83).
  """
  @spec env(t()) :: [{String.t(), nil}]
  def env(:aws),
    do:
      for(name <- ~w(AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN), do: {name, nil})

  def env(_provider), do: []

  defp present(""), do: nil
  defp present(value), do: value

  @doc """
  Reads the tenancy and the region of `profile` from the contents of an OCI configuration file.

      iex> Ehos.Dev.Server.Provider.parse_oci_config("[DEFAULT]\\nuser=u\\ntenancy=ocid1.tenancy.oc1..t\\nregion=eu-frankfurt-1\\n", "DEFAULT")
      {:ok, %{tenancy: "ocid1.tenancy.oc1..t", region: "eu-frankfurt-1"}}
  """
  @spec parse_oci_config(String.t(), String.t()) ::
          {:ok, %{tenancy: String.t(), region: String.t()}} | {:error, String.t()}
  def parse_oci_config(contents, profile) do
    {_section, sections} =
      contents
      |> String.split(~r/\R/)
      |> Enum.map(&String.trim/1)
      |> Enum.reduce({nil, %{}}, &config_line/2)

    # A profile inherits what it does not set from [DEFAULT], as the OCI SDKs read it.
    case Map.merge(Map.get(sections, "DEFAULT", %{}), Map.get(sections, profile, %{})) do
      %{"tenancy" => tenancy, "region" => region} when tenancy != "" and region != "" ->
        {:ok, %{tenancy: tenancy, region: region}}

      _other ->
        {:error, "~/.oci/config has no `tenancy` and `region` in its [#{profile}] profile"}
    end
  end

  defp config_line("[" <> rest, {_section, sections}),
    do: {String.trim_trailing(rest, "]"), sections}

  defp config_line(line, {section, sections}) when is_binary(section) do
    case String.split(line, "=", parts: 2) do
      [key, value] ->
        {key, value} = {String.trim(key), String.trim(value)}
        {section, Map.update(sections, section, %{key => value}, &Map.put(&1, key, value))}

      _other ->
        {section, sections}
    end
  end

  defp config_line(_line, acc), do: acc
end
