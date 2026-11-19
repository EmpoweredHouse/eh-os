defmodule Ehos.Domains.Name do
  @moduledoc """
  A domain as a mapping keeps it, and whether one may be mapped (D-155): lowercase, as its IDNA
  A-label, with no trailing dot, at most 200 characters, of at least two labels; under one of the
  domains the installation allows and on no public suffix, and never the console's host or a name
  under it.

  A name is *under* a domain when it is that domain, or ends with `.` and that domain, on a label
  boundary. Whether a name is a public suffix is the Public Suffix List's, with its private section,
  wildcards and exceptions, as the `public_sufx` library carries it.
  """

  @max_length 200

  @typedoc """
  Why a name may not be mapped: `:invalid`, not a domain name of at least two labels and at most
  200 characters; `:not_allowed`, under none of the allowed domains; `:public_suffix`, a public
  suffix, or under an allowed domain that is one; `:console_host`, the console's host or a name
  under it.
  """
  @type refusal :: :invalid | :not_allowed | :public_suffix | :console_host

  @doc """
  `given` as a mapping keeps it: trimmed, without one trailing dot, its Unicode labels as their
  IDNA A-labels (UTS #46), lowercase. `{:error, :invalid}` for anything that is not a domain name
  of at least two labels and at most 200 characters.

      iex> Ehos.Domains.Name.normal(" Ledger.Client.Example. ")
      {:ok, "ledger.client.example"}
      iex> Ehos.Domains.Name.normal("księgi.client.example")
      {:ok, "xn--ksigi-l0a.client.example"}
      iex> Ehos.Domains.Name.normal("example")
      {:error, :invalid}
      iex> Ehos.Domains.Name.normal("*.client.example")
      {:error, :invalid}
      iex> Ehos.Domains.Name.normal("..client.example")
      {:error, :invalid}
      iex> Ehos.Domains.Name.normal("\u3002ledger.client.example")
      {:error, :invalid}
  """
  @spec normal(term()) :: {:ok, String.t()} | {:error, :invalid}
  def normal(given) when is_binary(given) and byte_size(given) <= @max_length * 4 do
    given
    |> String.trim()
    |> String.replace_suffix(".", "")
    |> a_label()
    |> checked()
  end

  def normal(_given), do: {:error, :invalid}

  defp a_label(""), do: :error

  # IDNA drops an empty label, so `..ledger.client.example` would become another name; UTS #46
  # maps these to a dot too.
  @dots ["\u3002", "\uFF0E", "\uFF61"]

  defp a_label(name) do
    dotted = if String.valid?(name), do: String.replace(name, @dots, "."), else: ""

    if dotted != "" and not String.starts_with?(dotted, ".") and
         not String.contains?(dotted, ".."),
       do: name |> String.to_charlist() |> :idna.encode(uts46: true) |> idna2008(),
       else: :error
  catch
    # idna raises or exits on a label it cannot map; that is a name that is not one.
    _kind, _reason -> :error
  end

  # #1735: UTS #46 in idna 8 maps symbols and emoji, such as `≠` or `😀`, that IDNA2008 does not
  # allow, and a certificate authority may refuse. The A-label is kept only when IDNA2008 reads
  # it back; idna exits when it does not.
  defp idna2008(a_label) do
    _ = :idna.decode(a_label)
    to_string(a_label)
  end

  # The installation's own rule for a DNS name, which its allowed domains follow too.
  defp checked(name) when is_binary(name) do
    if Ehos.Installation.domain_name?(name), do: {:ok, name}, else: {:error, :invalid}
  end

  defp checked(:error), do: {:error, :invalid}

  @doc """
  Whether `name` is under `domain`: that domain, or a name that ends with `.` and it.

      iex> Ehos.Domains.Name.under?("ledger.client.example", "client.example")
      true
      iex> Ehos.Domains.Name.under?("client.example", "client.example")
      true
      iex> Ehos.Domains.Name.under?("otherclient.example", "client.example")
      false
  """
  @spec under?(String.t(), String.t()) :: boolean()
  def under?(name, domain), do: name == domain or String.ends_with?(name, "." <> domain)

  @doc """
  Whether `name`, as `normal/1` keeps it, may be mapped on an installation that allows `allowed`
  and whose console is at `host`. The console's host comes first, so a name under it is refused as
  one even when an allowed domain holds it.

      iex> Ehos.Domains.Name.mappable("ledger.client.example", ["client.example"], "ehos.client.example")
      :ok
      iex> Ehos.Domains.Name.mappable("ledger.other.example", ["client.example"], "ehos.client.example")
      {:error, :not_allowed}
      iex> Ehos.Domains.Name.mappable("a.ehos.client.example", ["client.example"], "ehos.client.example")
      {:error, :console_host}
      iex> Ehos.Domains.Name.mappable("ledger.co.uk", ["co.uk"], "ehos.client.example")
      {:error, :public_suffix}
      iex> Ehos.Domains.Name.mappable("bucket.s3.amazonaws.com", ["amazonaws.com"], "ehos.client.example")
      {:error, :public_suffix}
  """
  @spec mappable(String.t(), [String.t()], String.t()) :: :ok | {:error, refusal()}
  def mappable(name, allowed, host) do
    cond do
      under?(name, host) -> {:error, :console_host}
      not Enum.any?(allowed, &under?(name, &1)) -> {:error, :not_allowed}
      public_suffix?(name, allowed) -> {:error, :public_suffix}
      true -> :ok
    end
  end

  # A public suffix at the name, at an allowed domain it is under, or between the two: a name below
  # one belongs to whoever registers it there. The name's own suffix is the longest on its way up,
  # so it is at or below the allowed domain whenever any suffix is.
  defp public_suffix?(name, allowed) do
    suffix = PublicSufx.public_suffix(name)
    is_binary(suffix) and Enum.any?(allowed, &(under?(name, &1) and under?(suffix, &1)))
  end
end
