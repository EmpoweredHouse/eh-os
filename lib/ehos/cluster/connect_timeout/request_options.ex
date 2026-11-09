defimpl K8s.Conn.RequestOptions, for: Ehos.Cluster.ConnectTimeout do
  alias K8s.Conn.RequestOptions

  @spec generate(Ehos.Cluster.ConnectTimeout.t()) :: RequestOptions.generate_t()
  def generate(%{auth: auth}) do
    with {:ok, options} <- RequestOptions.generate(auth) do
      timeout = Ehos.Cluster.ConnectTimeout.timeout()
      {:ok, %{options | ssl_options: options.ssl_options ++ [timeout: timeout]}}
    end
  end
end
