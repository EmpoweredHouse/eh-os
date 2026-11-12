defmodule Ehos.Operator.DeleteOptionsBody do
  @moduledoc """
  Encodes a request's body as JSON, a `DELETE`'s included, in place of the `k8s` library's
  `K8s.Middleware.Request.EncodeBody`, which sends a `DELETE` with no body. A `DELETE` carries its
  preconditions only in its body, as `DeleteOptions`: `Ehos.Operator.KubeImpl.delete_exact/6`
  puts this middleware in the place of the library's for its one call (D-170).
  """

  @behaviour K8s.Middleware.Request

  alias K8s.Middleware.Request

  @impl true
  def call(%Request{body: nil} = request), do: {:ok, request}

  def call(%Request{body: body} = request) do
    with {:ok, encoded} <- Jason.encode(body), do: {:ok, %Request{request | body: encoded}}
  end

  @doc "`conn` with this middleware in the place of the library's body encoder, run first."
  @spec into(K8s.Conn.t()) :: K8s.Conn.t()
  def into(%K8s.Conn{middleware: middleware} = conn) do
    request = [__MODULE__ | List.delete(middleware.request, K8s.Middleware.Request.EncodeBody)]

    %{conn | middleware: %{middleware | request: request}}
  end
end
