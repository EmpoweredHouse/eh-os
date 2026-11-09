defmodule Ehos.Installation.Domain do
  @moduledoc """
  Reads and checks the installation's domain (D-158, D-162): the seven DNS records a company
  makes for an installation with public certificates, the state of each at the company's name
  servers from the last check, and the application addresses still without a certificate.

  `read/1` is the one function the console's page for the domain and
  `GET /api/v1/installation/domain` call, so both show the same; the page lists the addresses
  through `addresses/1`, with the same check and the same list, once it is connected.
  `check_now/1` checks at once, for a person, at most once a minute; `check_due/0` checks once a
  day, for `Ehos.Installation.Domain.Checker`. The check itself is `Ehos.Installation.Domain.Check`, which
  asks the questions ehos-tools' installer asks.

  The records' values come from the installer, through the chart's `publicCertificates.records`,
  as `EHOS_DOMAIN_RECORDS` (`values_from_env/1`); the console's host is the issuer's. The records'
  purposes are the installer's words (`EhosPlatform.DomainRecords.records/1` in ehos-tools).
  """

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Environments
  alias Ehos.Installation.Cluster
  alias Ehos.Installation.Domain.Check
  alias Ehos.Installation.Domain.Checked
  alias Ehos.Installation.Settings
  alias Ehos.Repo

  require Logger

  # A person's check at most this often: each asks every name server about ten questions.
  @check_spacing_seconds 60

  # EHOS's own check, once a day.
  @check_every_seconds 24 * 60 * 60

  @typedoc """
  One record the company makes: its name, type and value, what it is for, and what does not work
  without it.
  """
  @type dns_record :: %{
          name: String.t(),
          type: String.t(),
          value: String.t(),
          purpose: String.t(),
          without: String.t()
        }

  @typedoc """
  The values only the installer knows (D-162): the server's IPv4 address, acme-dns's name for the
  console's challenge (`<id>._acme-dns.<host>`), and the URIs of the console's and the addresses'
  Let's Encrypt accounts.
  """
  @type values :: %{
          address: String.t(),
          challenge: String.t(),
          console_account: String.t(),
          addresses_account: String.t()
        }

  @typedoc """
  What the chart says: `:off` without public certificates, `:unknown` with them but no values,
  as from an installer before D-162, or the values.
  """
  @type said :: :off | :unknown | values()

  @typedoc "A record with its state from the last check and, when it is not right, what to do."
  @type record_reading :: %{
          name: String.t(),
          type: String.t(),
          value: String.t(),
          purpose: String.t(),
          without: String.t(),
          state: Check.state(),
          found: [String.t()],
          advice: String.t() | nil
        }

  @typedoc "An address of an application whose certificate is not ready, and why."
  @type address :: %{name: String.t(), reason: String.t() | nil, message: String.t() | nil}

  @typedoc """
  A reading. `public_certificates` says whether the installation has them, `known` whether the
  chart gave the values; without both, `records` is empty. `checked_at` is `nil` before the first
  check, and `checked_by` `nil` for EHOS's own check. `addresses` is `:unavailable` when the
  cluster could not be read, and `:unlisted` when the reading was asked for without them.
  """
  @type t :: %{
          host: String.t(),
          public_certificates: boolean(),
          known: boolean(),
          zone: String.t() | nil,
          servers: [String.t()],
          checked_at: DateTime.t() | nil,
          checked_by: String.t() | nil,
          error: String.t() | nil,
          records: [record_reading()],
          problems: [%{kind: atom(), name: String.t(), found: [String.t()], advice: String.t()}],
          addresses: [address()] | :unavailable | :unlisted
        }

  @doc """
  The seven records for `host` with `values`, in the order the installer prints them.

      iex> Ehos.Installation.Domain.records("ehos.client.example", %{
      ...>   address: "203.0.113.10",
      ...>   challenge: "4f2c._acme-dns.ehos.client.example",
      ...>   console_account: "https://acme-v02.api.letsencrypt.org/acme/acct/1",
      ...>   addresses_account: "https://acme-v02.api.letsencrypt.org/acme/acct/2"
      ...> }) |> Enum.map(&{&1.name, &1.type, &1.value})
      [
        {"ehos.client.example", "A", "203.0.113.10"},
        {"*.ehos.client.example", "A", "203.0.113.10"},
        {"_acme-dns.ehos.client.example", "NS", "ehos.client.example."},
        {"_acme-challenge.ehos.client.example", "CNAME", "4f2c._acme-dns.ehos.client.example."},
        {"ehos.client.example", "CAA", ~s(0 issue "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/1; validationmethods=dns-01")},
        {"ehos.client.example", "CAA", ~s(0 issuewild ";")},
        {"*.ehos.client.example", "CAA", ~s(0 issue "letsencrypt.org; accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/2; validationmethods=http-01")}
      ]
  """
  @spec records(String.t(), values()) :: [dns_record()]
  def records(host, values) do
    [
      %{
        name: host,
        type: "A",
        value: values.address,
        purpose: "Sends the console's host to the server.",
        without: "Without it, no person and no pipeline reaches the console at this host."
      },
      %{
        name: "*.#{host}",
        type: "A",
        value: values.address,
        purpose: "Sends the address of each application to the server.",
        without:
          "Without it, no application answers at its address, and Let's Encrypt cannot give " <>
            "an address its certificate, since it checks the address over HTTP."
      },
      %{
        name: "_acme-dns.#{host}",
        type: "NS",
        value: "#{host}.",
        purpose: "Lets acme-dns on the server answer for the console's DNS challenge.",
        without:
          "Without it, Let's Encrypt cannot read the console's challenge: the console gets no " <>
            "certificate, and its certificate is not renewed. A DNS provider that takes no NS " <>
            "record under a zone cannot hold the host."
      },
      %{
        name: "_acme-challenge.#{host}",
        type: "CNAME",
        value: "#{values.challenge}.",
        purpose: "Points Let's Encrypt to the record that acme-dns writes for the console.",
        without:
          "Without it, Let's Encrypt does not find the console's challenge: the console gets " <>
            "no certificate, and its certificate is not renewed."
      },
      %{
        name: host,
        type: "CAA",
        value: caa(values.console_account, "dns-01"),
        purpose: "Lets only the console's account get a certificate for the console's host.",
        without:
          "Without it, any certificate authority, and any Let's Encrypt account, can issue a " <>
            "certificate for the console's host. The console still works. A first ehosctl " <>
            "install refuses to install EHOS without it; an upgrade only warns."
      },
      %{
        name: host,
        type: "CAA",
        value: ~s(0 issuewild ";"),
        purpose: "Lets no account get a wildcard certificate for the console's host.",
        without:
          "Without it, the console's account can get a wildcard certificate, which covers " <>
            "every application's address. Everything still works. A first ehosctl install " <>
            "refuses to install EHOS without it; an upgrade only warns."
      },
      %{
        name: "*.#{host}",
        type: "CAA",
        value: caa(values.addresses_account, "http-01"),
        purpose:
          "Lets only the addresses' account get a certificate for an application's address.",
        without:
          "Without it, Let's Encrypt follows the console's CAA record for each address, which " <>
            "admits the console's account alone: no address gets a new certificate, and none " <>
            "is renewed."
      }
    ]
  end

  defp caa(account, method),
    do: ~s(0 issue "letsencrypt.org; accounturi=#{account}; validationmethods=#{method}")

  @doc """
  The installation's domain as the last check saw it, for `scope`, who must hold one of D-82's
  platform capabilities anywhere, as for the Installation page; otherwise the refusal is recorded
  as `installation.domain_read`. The addresses' certificates are listed now, one list of the
  cluster, unless `addresses: false` asks for the reading without them, as the console's page does
  for its first render (`addresses/1`).
  """
  @spec read(Scope.t() | nil, [{:addresses, boolean()}]) :: {:ok, t()} | {:error, :forbidden}
  def read(scope, opts \\ []) do
    with :ok <- Environments.may_read(scope, "installation.domain_read"),
         do: {:ok, reading(Keyword.get(opts, :addresses, true))}
  end

  @doc """
  The application addresses whose certificate is not ready, listed now, for `scope`, who may read
  the domain as for `read/1`, and as `read/1` lists them. The console's page lists them so
  once it is connected, after a first render without them.
  """
  @spec addresses(Scope.t() | nil) :: {:ok, [address()] | :unavailable} | {:error, :forbidden}
  def addresses(scope) do
    with :ok <- Environments.may_read(scope, "installation.domain_read"),
         do: {:ok, listed_addresses(true)}
  end

  @doc """
  Checks the records now, for `scope`, who may read them (`read/1`); a refusal is recorded as
  `installation.domain_check`. Refused with `:not_public` on an installation without public
  certificates, `:unknown` when the chart gave no values, and `{:too_soon, seconds}` when the last
  check started less than a minute ago, with the seconds to wait, also while that check runs or
  after it failed.
  """
  @spec check_now(Scope.t() | nil) ::
          {:ok, t()}
          | {:error, :forbidden | :not_public | :unknown | {:too_soon, pos_integer()}}
  def check_now(scope) do
    with :ok <- Environments.may_read(scope, "installation.domain_check"),
         {:ok, values} <- known(),
         {:ok, _claim} <- claimed(host(), @check_spacing_seconds) do
      :ok = check(values, by(scope))
      {:ok, reading(true)}
    end
  end

  @doc """
  Checks the records when the last check is a day old or there is none, as
  `Ehos.Installation.Domain.Checker` asks every hour: `:checked`, or `:not_due`, also on an
  installation with no values to check.
  """
  @spec check_due() :: :checked | :not_due
  def check_due do
    with {:ok, values} <- known(),
         {:ok, claim} <- claimed(host(), @check_every_seconds) do
      :ok = retried_within_the_hour(fn -> check(values, nil) end, host(), claim)
      :checked
    else
      _not_due -> :not_due
    end
  end

  defp known do
    case Settings.current().domain_records() do
      :off -> {:error, :not_public}
      :unknown -> {:error, :unknown}
      values -> {:ok, values}
    end
  end

  # A check is claimed before it runs, in one statement, so that two that start together, from two
  # people or two governance nodes, run once: the claim is taken when no check of the host was
  # claimed in the last `seconds`. A check claimed that never ended holds its claim as long: a
  # check is bounded well inside a minute (Ehos.DNS, Ehos.Installation.Domain.Check).
  defp claimed(host, seconds) do
    now = Ehos.Clock.current().utc_now()
    since = DateTime.add(now, -seconds)

    case Repo.insert_all(Checked, [%{host: host, claimed_at: now}],
           on_conflict:
             from(c in Checked, where: c.claimed_at <= ^since, update: [set: [claimed_at: ^now]]),
           conflict_target: :host
         ) do
      {1, _rows} -> {:ok, now}
      {0, _rows} -> {:error, {:too_soon, waited(host, now, seconds)}}
    end
  end

  defp waited(host, now, seconds) do
    %Checked{claimed_at: at} = Repo.get!(Checked, host)
    max(seconds - DateTime.diff(now, at), 1)
  end

  defp by(%Scope{person: %{email: email}}), do: email
  defp by(_scope), do: nil

  defp check(values, by) do
    host = host()
    result = host |> records(values) |> Check.run(Ehos.DNS.current())

    if result.error,
      do: Logger.warning("The DNS records of #{host} were not all checked: #{result.error}")

    {1, _rows} =
      Repo.update_all(
        from(c in Checked, where: c.host == ^host),
        set: [checked_at: Ehos.Clock.current().utc_now(), checked_by: by, result: stored(result)]
      )

    :ok
  end

  # The daily check, when it fails, leaves its claim as an hour old less than a day, so that the
  # checker's next pass, an hour on, checks again; and only its own claim. A person's check keeps
  # its claim, so that a check that fails still comes at most once a minute.
  defp retried_within_the_hour(check, host, claim) do
    check.()
  catch
    kind, reason ->
      retry = DateTime.add(claim, -@check_every_seconds + 60 * 60)

      {_count, _rows} =
        Repo.update_all(from(c in Checked, where: c.host == ^host and c.claimed_at == ^claim),
          set: [claimed_at: retry]
        )

      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  # The last check that ended: a claim alone is none.
  defp last_check(host),
    do: Repo.one(from c in Checked, where: c.host == ^host and not is_nil(c.checked_at))

  @doc "The console's host, which every record is at or under."
  @spec host() :: String.t()
  def host do
    # The issuer is an absolute URL, which config/runtime.exs checks at start.
    case URI.parse(Ehos.Credentials.issuer()) do
      %URI{host: host} when is_binary(host) -> host
    end
  end

  defp reading(addresses?) do
    host = host()
    said = Settings.current().domain_records()
    # A check means something only for the values the chart gives now.
    checked = if is_map(said), do: last_check(host)
    result = if checked, do: loaded(checked.result), else: %{}

    %{
      host: host,
      public_certificates: said != :off,
      known: is_map(said),
      zone: result[:zone],
      servers: result[:servers] || [],
      checked_at: checked && checked.checked_at,
      checked_by: checked && checked.checked_by,
      error: result[:error],
      records: record_readings(host, said, checked && (result[:records] || [])),
      problems: Enum.map(result[:problems] || [], &Map.put(&1, :advice, advice(&1, host))),
      addresses: listed_addresses(addresses?)
    }
  end

  # Each record as the last check saw it: one whose name, type and value it did not check, as one
  # whose value changed since, is not checked yet.
  # Before the first check, a record is not checked, and there is nothing to do about it yet.
  defp record_readings(host, said, nil) when is_map(said),
    do:
      for(
        record <- records(host, said),
        do: Map.merge(record, %{state: :unchecked, found: [], advice: nil})
      )

  defp record_readings(host, said, checked) when is_map(said) do
    for record <- records(host, said) do
      seen =
        Enum.find(
          checked,
          &(&1.name == record.name and &1.type == record.type and &1.value == record.value)
        ) ||
          %{state: :unchecked, found: []}

      reading = Map.merge(record, %{state: seen.state, found: seen.found})
      Map.put(reading, :advice, advice(reading, host))
    end
  end

  defp record_readings(_host, _said, _checked), do: []

  @doc """
  What to do about a record that is not right, or a problem, as one sentence or two; `nil` for a
  record that is there, or that no name server answered for, which the check's `error` explains.
  """
  @spec advice(map(), String.t()) :: String.t() | nil
  def advice(%{state: :there}, _host), do: nil

  def advice(%{state: :missing, type: type, name: name}, _host),
    do: "Your name servers give no #{type} record at #{name}. Make the record with this value."

  def advice(%{state: :other, found: found}, _host),
    do:
      "Your name servers give #{Enum.join(found, ", ")} in place of this value. Change the value."

  def advice(%{state: :cname, found: found, name: name}, _host),
    do:
      "#{name} is a CNAME to #{Enum.join(found, ", ")}, and a CNAME can hold no other record. " <>
        "Remove the CNAME, then make this record."

  # The check's `error` says why no name server answered, once for every record.
  def advice(%{state: :unchecked}, _host), do: nil

  def advice(%{kind: :aaaa, name: name, found: found}, _host),
    do:
      "#{name} has an AAAA record (#{Enum.join(found, ", ")}). The server answers on its IPv4 " <>
        "address only. Remove the AAAA record."

  def advice(%{kind: :caa, name: name, found: found}, _host),
    do:
      "#{name} has another CAA record: #{Enum.join(found, ", ")}. Let's Encrypt follows it too. " <>
        "Remove it."

  def advice(%{kind: :edge, name: name}, host),
    do:
      "#{name} has a record of its own. A mapped domain points to #{name}, so the wildcard " <>
        "*.#{host} must answer for it. Remove each record at #{name}."

  # The addresses' certificates that are not ready (D-162): cert-manager's Ready condition.
  defp listed_addresses(false), do: :unlisted

  defp listed_addresses(true) do
    case Cluster.current().list(:address_certificates) do
      {:ok, certificates} ->
        certificates
        |> Enum.filter(&is_map/1)
        |> Enum.reject(&ready?/1)
        |> Enum.map(&address/1)
        |> Enum.sort_by(& &1.name)

      {:error, reason} ->
        Logger.warning(
          "The addresses' certificates could not be listed: #{Ehos.Cluster.describe(reason)}"
        )

        :unavailable
    end
  end

  defp ready?(certificate), do: ready_condition(certificate)["status"] == "True"

  defp ready_condition(certificate) do
    conditions = get_in(certificate, ["status", "conditions"])

    Enum.find(
      if(is_list(conditions), do: conditions, else: []),
      %{},
      &(is_map(&1) and &1["type"] == "Ready")
    )
  end

  defp address(certificate) do
    condition = ready_condition(certificate)

    %{
      name: certificate_name(certificate),
      reason: text(condition["reason"]),
      message: text(condition["message"])
    }
  end

  defp certificate_name(%{"spec" => %{"dnsNames" => [name | _rest]}}) when is_binary(name),
    do: name

  defp certificate_name(%{"metadata" => %{"name" => name}}) when is_binary(name), do: name
  defp certificate_name(_certificate), do: "(unnamed)"

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: nil

  # A check as the database keeps it: JSON, with the states as their names.
  defp stored(result) do
    %{
      "zone" => result.zone,
      "servers" => result.servers,
      "error" => result.error,
      "records" =>
        Enum.map(result.records, fn record ->
          %{
            "name" => record.name,
            "type" => record.type,
            "value" => record.value,
            "state" => Atom.to_string(record.state),
            "found" => record.found
          }
        end),
      "problems" =>
        Enum.map(result.problems, fn problem ->
          %{
            "kind" => Atom.to_string(problem.kind),
            "name" => problem.name,
            "found" => problem.found
          }
        end)
    }
  end

  @states %{
    "there" => :there,
    "missing" => :missing,
    "other" => :other,
    "cname" => :cname,
    "unchecked" => :unchecked
  }
  @kinds %{"aaaa" => :aaaa, "caa" => :caa, "edge" => :edge}

  defp loaded(result) do
    %{
      zone: result["zone"],
      servers: result["servers"] || [],
      error: result["error"],
      records: Enum.flat_map(result["records"] || [], &loaded_record/1),
      problems: Enum.flat_map(result["problems"] || [], &loaded_problem/1)
    }
  end

  defp loaded_record(
         %{"name" => name, "type" => type, "value" => value, "state" => state} = record
       )
       when is_map_key(@states, state),
       do: [
         %{
           name: name,
           type: type,
           value: value,
           state: @states[state],
           found: record["found"] || []
         }
       ]

  defp loaded_record(_record), do: []

  defp loaded_problem(%{"kind" => kind, "name" => name} = problem) when is_map_key(@kinds, kind),
    do: [%{kind: @kinds[kind], name: name, found: problem["found"] || []}]

  defp loaded_problem(_problem), do: []

  @doc """
  What the chart says of the records' values, `EHOS_DOMAIN_RECORDS` (D-162), unset without public
  certificates: `:off`, `:unknown` for `{}`, or the values. `{:error, message}` for anything else,
  on which the governance plane does not start.

      iex> Ehos.Installation.Domain.values_from_env(nil)
      {:ok, :off}

      iex> Ehos.Installation.Domain.values_from_env("{}")
      {:ok, :unknown}
  """
  @spec values_from_env(String.t() | nil) :: {:ok, said()} | {:error, String.t()}
  def values_from_env(nil), do: {:ok, :off}

  def values_from_env(json) do
    case Jason.decode(json) do
      {:ok, object} when object == %{} -> {:ok, :unknown}
      {:ok, object} when is_map(object) -> values(object)
      _not_an_object -> {:error, "the DNS records' values are not a JSON object"}
    end
  end

  @value_keys %{
    "address" => :address,
    "challenge" => :challenge,
    "consoleAccount" => :console_account,
    "addressesAccount" => :addresses_account
  }

  defp values(object) do
    with [] <- Enum.sort(Map.keys(object)) -- Enum.sort(Map.keys(@value_keys)),
         [] <- Enum.sort(Map.keys(@value_keys)) -- Enum.sort(Map.keys(object)),
         true <- Enum.all?(object, &valid?/1) do
      {:ok, Map.new(object, fn {key, value} -> {@value_keys[key], value} end)}
    else
      _invalid ->
        {:error,
         "the DNS records' values are address, challenge, consoleAccount and addressesAccount: " <>
           "an IPv4 address, a DNS name, and two https URLs"}
    end
  end

  defp valid?({"address", value}),
    do:
      is_binary(value) and
        match?({:ok, _ip}, :inet.parse_ipv4strict_address(String.to_charlist(value)))

  defp valid?({"challenge", value}),
    do:
      is_binary(value) and
        String.match?(value, ~r/\A([a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9])?\.)+[a-z0-9-]{2,63}\z/)

  defp valid?({_account, value}),
    do: is_binary(value) and String.match?(value, ~r{\Ahttps://[^\s"';]+\z})
end
