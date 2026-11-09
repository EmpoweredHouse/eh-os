defmodule Ehos.ExitingHTTPProvider do
  @moduledoc """
  A `k8s` HTTP provider whose every request exits, as a request does when the library's own
  processes fail: for proving that `Ehos.Cluster.ClientImpl.read/3` returns such a failure to its caller
  instead of taking the caller down.
  """

  @behaviour K8s.Client.Provider

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  # Every function exits by design, which is what dialyzer's no_return would report.
  @dialyzer {:nowarn_function,
             request: 5,
             stream: 5,
             stream_to: 6,
             websocket_request: 3,
             websocket_stream: 3,
             websocket_stream_to: 4}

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
