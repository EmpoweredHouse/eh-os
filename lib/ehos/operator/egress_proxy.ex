defmodule Ehos.Operator.EgressProxy do
  @moduledoc """
  The configuration of an egress proxy, Squid, for the hosts it admits (D-125, D-135).

  The governance plane's proxy and each application's are the same Squid, from EHOS's own image
  (D-26), and the same configuration: the chart writes the governance plane's
  (`ehos.egressProxyConfig` in `deploy/charts/ehos/templates/_helpers.tpl`), the operator each
  application's from this module, and a test holds the two equal for the governance plane's host.

  Each host is admitted on its own port alone. A `CONNECT` is admitted only to a host and port
  named, by the name in its line, matched with no reverse lookup (`-n`), so an address written as a
  number is refused. In each tunnel Squid then peeks at the TLS client hello and splices it only when
  the hello names that same host: a tunnel opened to an admitted host cannot carry TLS for another
  on the same front end (#692). A hello that names no server would match the `CONNECT` line's name,
  which `ssl::server_name --client-requested` falls back to, so a helper, `sni_given/0`, refuses it
  first; Squid hands the helper the name URL-quoted (`%#`), so a name that carries a line break
  cannot write an answer of its own, and the helper's queue is longer than the file descriptors
  Squid may hold, so a lookup is always answered: one left unanswered would be spliced. Squid peeks
  only on a port with a certificate, which the pod makes at start and never shows to a client whose
  tunnel it splices. Everything else is refused, plain HTTP among it. It caches nothing, logs to
  standard output and keeps its pid in /tmp, on a read-only root; its file descriptors are capped,
  since Squid sizes its tables from the container's limit.
  """

  @typedoc "A host the proxy admits, on the port it is admitted on."
  @type host :: {String.t(), 1..65_535}

  @doc """
  Squid's configuration for `hosts`, in the order given, each admitted on its own port alone.
  """
  @spec config([host(), ...]) :: String.t()
  def config([_ | _] = hosts) do
    numbered = Enum.with_index(hosts, 1)

    acls =
      for {{host, port}, n} <- numbered do
        [
          "acl host_#{n} dstdomain -n #{host}",
          "acl port_#{n} port #{port}",
          "acl name_#{n} ssl::server_name --client-requested #{host}"
        ]
      end

    Enum.join(
      [
        "http_port 3128 ssl-bump tls-cert=/tmp/proxy.pem generate-host-certificates=off",
        "acl client_hello at_step SslBump1",
        "external_acl_type sni_given ttl=3600 negative_ttl=3600 children-max=1 " <>
          "concurrency=1000 queue-size=8192 %#ssl::>sni /bin/sh /etc/squid/ehos/sni-given.sh",
        "acl names_a_server external sni_given"
      ] ++
        List.flatten(acls) ++
        ["http_access deny !CONNECT"] ++
        for({_host, n} <- numbered, do: "http_access allow CONNECT host_#{n} port_#{n}") ++
        [
          "http_access deny all",
          "ssl_bump peek client_hello",
          "ssl_bump terminate !names_a_server"
        ] ++
        for({_host, n} <- numbered, do: "ssl_bump splice host_#{n} port_#{n} name_#{n}") ++
        [
          "ssl_bump terminate all",
          "cache deny all",
          "cache_mem 0",
          "access_log stdio:/dev/stdout",
          "cache_log stdio:/dev/stderr",
          "pid_filename /tmp/squid.pid",
          "coredump_dir /tmp",
          "pinger_enable off",
          "max_filedescriptors 4096",
          "shutdown_lifetime 1 seconds"
        ],
      "\n"
    ) <> "\n"
  end

  @doc """
  Squid's external ACL helper. Each line is a lookup's channel, then the client hello's server name,
  URL-quoted, `-` when the hello names none; the answer is the channel and OK when it names one,
  ERR otherwise.
  """
  @spec sni_given() :: String.t()
  def sni_given do
    """
    #!/bin/sh
    while read -r channel name _rest; do
      if [ "$name" = "-" ]; then echo "$channel ERR"; else echo "$channel OK"; fi
    done
    """
  end
end
