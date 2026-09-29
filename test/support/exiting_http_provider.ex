defmodule Ehos.ExitingHTTPProvider do
  @moduledoc """
  A `k8s` HTTP provider whose every request exits, as a request does when the library's own
  processes fail: for proving that `Ehos.Cluster.run/3` returns such a failure to its caller
  instead of taking the caller down.
  """

  @behaviour K8s.Client.Provider

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  @impl true
  def request(_method, _uri, _body, _headers, _opts), do: exit(:connection_registry_down)

  @impl true
  def stream(_method, _uri, _body, _headers, _opts), do: exit(:connection_registry_down)

  @impl true
  def stream_to(_method, _uri, _body, _headers, _opts, _to), do: exit(:connection_registry_down)

  @impl true
  def websocket_request(_uri, _headers, _opts), do: exit(:connection_registry_down)

  @impl true
  def websocket_stream(_uri, _headers, _opts), do: exit(:connection_registry_down)

  @impl true
  def websocket_stream_to(_uri, _headers, _opts, _to), do: exit(:connection_registry_down)
end
