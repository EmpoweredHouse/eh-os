# test/apps and tools/ehos_dev hold applications of their own, formatted by their own .formatter.exs as
# subdirectories; their dependencies are not ours to format.
[
  import_deps: [:ecto, :ecto_sql, :phoenix],
  # StreamData's own, which `import_deps` cannot read: the formatter runs in :dev, and stream_data
  # is a dependency of :test alone (#1403).
  locals_without_parens: [all: :*, check: 1, check: 2, property: 1, property: 2],
  subdirectories: ["priv/*/migrations", "test/apps/*", "tools/ehos_dev"],
  plugins: [Phoenix.LiveView.HTMLFormatter],
  inputs:
    ["*.{heex,ex,exs}", "priv/*/seeds.exs"] ++
      Enum.reject(
        Path.wildcard("{config,lib,test,conformance}/**/*.{heex,ex,exs}"),
        &String.starts_with?(&1, "test/apps/")
      )
]
