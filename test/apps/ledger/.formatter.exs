# Checked by EHOS's `mix format` as a subdirectory, which resolves `import_deps` against EHOS's own
# dependencies, so the DSL's calls without parentheses are named here instead.
[
  locals_without_parens: [
    actor: 3,
    aggregate: 3,
    command: 2,
    command: 3,
    command: 4,
    context: 3,
    event: 2,
    event: 3,
    expect: 1,
    field: 2,
    forward: 2,
    get: 2,
    given: 2,
    identity: 1,
    match: 2,
    plug: 1,
    plug: 2,
    scenario: 2,
    subdomain: 3
  ],
  inputs: ["{mix,.formatter}.exs", "{config,lib,priv}/**/*.{ex,exs}"]
]
