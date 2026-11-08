# This file contains the configuration for Credo and you are probably reading
# this after creating it with `mix credo.gen.config`.
#
# If you find anything wrong or unclear in this file, please report an
# issue on GitHub: https://github.com/rrrene/credo/issues
#
%{
  #
  # You can have as many configs as you like in the `configs:` field.
  configs: [
    %{
      #
      # Run any config using `mix credo -C <name>`. If no config name is given
      # "default" is used.
      #
      name: "default",
      #
      # These are the files included in the analysis:
      files: %{
        #
        # You can give explicit globs or simply directories.
        # In the latter case `**/*.{ex,exs}` will be used.
        #
        included: [
          "lib/",
          # The conformance build's own code (D-66), which the test build compiles too.
          "conformance/lib/",
          "src/",
          "test/",
          "web/",
          "apps/*/lib/",
          "apps/*/src/",
          "apps/*/test/",
          "apps/*/web/",
          # eh-os's own checks, as credo sees them from tools/ehos_dev, which reads this file too.
          "credo/"
        ],
        excluded: [~r"/_build/", ~r"/deps/", ~r"/node_modules/"]
      },
      #
      # Load and configure plugins here:
      #
      plugins: [],
      #
      # If you create your own checks, you must specify the source files for
      # them here, so they can be loaded by Credo before running the analysis.
      #
      requires: [Path.expand("tools/ehos_dev/credo", __DIR__)],
      #
      # If you want to enforce a style guide and need a more traditional linting
      # experience, you can change `strict` to `true` below:
      #
      strict: true,
      #
      # To modify the timeout for parsing files, change this value:
      #
      parse_timeout: 5000,
      #
      # If you want to use uncolored output by default, you can change `color`
      # to `false` below:
      #
      color: true,
      #
      # You can customize the parameters of any check by adding a second element
      # to the tuple.
      #
      # To disable a check put `false` as second element:
      #
      #     {Credo.Check.Design.DuplicatedCode, false}
      #
      checks: %{
        enabled: [
          #
          ## Consistency Checks
          #
          {Credo.Check.Consistency.ExceptionNames, []},
          {Credo.Check.Consistency.LineEndings, []},
          {Credo.Check.Consistency.ParameterPatternMatching, []},
          {Credo.Check.Consistency.SpaceAroundOperators, []},
          {Credo.Check.Consistency.SpaceInParentheses, []},
          {Credo.Check.Consistency.TabsOrSpaces, []},

          #
          ## Design Checks
          #
          # You can customize the priority of any check
          # Priority values are: `low, normal, high, higher`
          #
          {Credo.Check.Design.AliasUsage,
           [priority: :low, if_nested_deeper_than: 2, if_called_more_often_than: 0]},
          {Credo.Check.Design.TagFIXME, []},
          # You can also customize the exit_status of each check.
          # If you don't want TODO comments to cause `mix credo` to fail, just
          # set this value to 0 (zero).
          #
          {Credo.Check.Design.TagTODO, [exit_status: 2]},

          #
          ## Readability Checks
          #
          {Credo.Check.Readability.AliasOrder, []},
          {Credo.Check.Readability.FunctionNames, []},
          {Credo.Check.Readability.LargeNumbers, []},
          {Credo.Check.Readability.MaxLineLength, [priority: :low, max_length: 120]},
          {Credo.Check.Readability.ModuleAttributeNames, []},
          {Credo.Check.Readability.ModuleDoc, []},
          {Credo.Check.Readability.ModuleNames, []},
          {Credo.Check.Readability.ParenthesesInCondition, []},
          {Credo.Check.Readability.ParenthesesOnZeroArityDefs, []},
          {Credo.Check.Readability.PipeIntoAnonymousFunctions, []},
          {Credo.Check.Readability.PredicateFunctionNames, []},
          {Credo.Check.Readability.PreferImplicitTry, []},
          {Credo.Check.Readability.RedundantBlankLines, []},
          {Credo.Check.Readability.Semicolons, []},
          {Credo.Check.Readability.SpaceAfterCommas, []},
          {Credo.Check.Readability.StringSigils, []},
          {Credo.Check.Readability.TrailingBlankLine, []},
          {Credo.Check.Readability.TrailingWhiteSpace, []},
          {Credo.Check.Readability.UnnecessaryAliasExpansion, []},
          {Credo.Check.Readability.VariableNames, []},
          {Credo.Check.Readability.WithSingleClause, []},

          #
          ## Refactoring Opportunities
          #
          {Credo.Check.Refactor.Apply, []},
          {Credo.Check.Refactor.CondStatements, []},
          {Credo.Check.Refactor.CyclomaticComplexity, []},
          {Credo.Check.Refactor.FilterCount, []},
          {Credo.Check.Refactor.FilterFilter, []},
          {Credo.Check.Refactor.FunctionArity, []},
          {Credo.Check.Refactor.LongQuoteBlocks, []},
          {Credo.Check.Refactor.MapJoin, []},
          {Credo.Check.Refactor.MatchInCondition, []},
          {Credo.Check.Refactor.NegatedConditionsInUnless, []},
          {Credo.Check.Refactor.NegatedConditionsWithElse, []},
          {Credo.Check.Refactor.Nesting, []},
          {Credo.Check.Refactor.RedundantWithClauseResult, []},
          {Credo.Check.Refactor.RejectReject, []},
          {Credo.Check.Refactor.UnlessWithElse, []},
          {Credo.Check.Refactor.WithClauses, []},

          #
          ## Warnings
          #
          {Credo.Check.Warning.ApplicationConfigInModuleAttribute, []},
          {Credo.Check.Warning.BoolOperationOnSameValues, []},
          {Credo.Check.Warning.Dbg, []},
          {Credo.Check.Warning.ExpensiveEmptyEnumCheck, []},
          {Credo.Check.Warning.IExPry, []},
          {Credo.Check.Warning.IoInspect, []},
          {Credo.Check.Warning.MissedMetadataKeyInLoggerConfig, []},
          {Credo.Check.Warning.OperationOnSameValues, []},
          {Credo.Check.Warning.OperationWithConstantResult, []},
          {Credo.Check.Warning.RaiseInsideRescue, []},
          {Credo.Check.Warning.SpecWithStruct, []},
          {Credo.Check.Warning.StructFieldAmount, []},
          {Credo.Check.Warning.UnsafeExec, []},
          {Credo.Check.Warning.UnusedEnumOperation, []},
          {Credo.Check.Warning.UnusedFileOperation, []},
          {Credo.Check.Warning.UnusedKeywordOperation, []},
          {Credo.Check.Warning.UnusedListOperation, []},
          {Credo.Check.Warning.UnusedMapOperation, []},
          {Credo.Check.Warning.UnusedPathOperation, []},
          {Credo.Check.Warning.UnusedRegexOperation, []},
          {Credo.Check.Warning.UnusedStringOperation, []},
          {Credo.Check.Warning.UnusedTupleOperation, []},
          {Credo.Check.Warning.WrongTestFilename, []},

          #
          ## eh-os's own checks, in tools/ehos_dev/credo/ (#1363)
          #
          # The files that still nest one when it was turned on; each pull request of #1363 that
          # flattens an area takes its files off, and #1369 the tests'. The developer tools' paths
          # are as credo sees them from tools/ehos_dev.
          {Ehos.Dev.Credo.NestedCaseOrWith,
           [
             files: %{
               excluded: [
                 # lib/
                 "lib/ehos/accounts.ex",
                 "lib/ehos/applications/ehos_yaml.ex",
                 "lib/ehos/applications/ehos_yaml/v2.ex",
                 "lib/ehos/applications/ehos_yaml/v3.ex",
                 "lib/ehos/applications/ehos_yaml/v4.ex",
                 "lib/ehos/applications/ehos_yaml/v5.ex",
                 "lib/ehos/applications/ehos_yaml/v6.ex",
                 "lib/ehos/applications/ehos_yaml/v7.ex",
                 "lib/ehos/builds.ex",
                 "lib/ehos/cluster/room.ex",
                 "lib/ehos/credentials.ex",
                 "lib/ehos/credentials/keys.ex",
                 "lib/ehos/deployment_identities/exchange.ex",
                 "lib/ehos/deployment_identities/github_accounts.ex",
                 "lib/ehos/deployment_identities/github_jwks.ex",
                 "lib/ehos/deployment_identities/github_token.ex",
                 "lib/ehos/deployments.ex",
                 "lib/ehos/deployments/application_overview.ex",
                 "lib/ehos/deployments/reads.ex",
                 "lib/ehos/deployments/realisation.ex",
                 "lib/ehos/environment_lifecycle.ex",
                 "lib/ehos/environments.ex",
                 "lib/ehos/environments/quotas.ex",
                 "lib/ehos/environments/templates.ex",
                 "lib/ehos/grants.ex",
                 "lib/ehos/mail.ex",
                 "lib/ehos/operator/deployment_controller.ex",
                 "lib/ehos/operator/deployment_controller/addresses.ex",
                 "lib/ehos/operator/deployment_controller/apply.ex",
                 "lib/ehos/operator/deployment_controller/data.ex",
                 "lib/ehos/operator/deployment_controller/egress.ex",
                 "lib/ehos/operator/deployment_controller/removal.ex",
                 "lib/ehos/operator/deployment_controller/secrets.ex",
                 "lib/ehos/operator/environment.ex",
                 "lib/ehos/operator/environment_controller.ex",
                 "lib/ehos/promotions.ex",
                 "lib/ehos/promotions/review.ex",
                 "lib/ehos/release.ex",
                 "lib/ehos/resources.ex",
                 "lib/ehos/role_bindings.ex",
                 "lib/ehos/sign_in/client.ex",
                 "lib/ehos/sign_in/code_store.ex",
                 "lib/ehos/sign_in/person_exchange.ex",
                 "lib/ehos/sign_in/token.ex",
                 "lib/ehos/telemetry.ex",
                 "lib/ehos_web/controllers/promotion_controller.ex",
                 "lib/ehos_web/live/application_live.ex",
                 "lib/ehos_web/live/applications_live.ex",
                 "lib/ehos_web/live/bindings_live.ex",
                 "lib/ehos_web/live/deploy_live.ex",
                 "lib/ehos_web/live/ehos_yaml_live.ex",
                 "lib/ehos_web/live/environment_live.ex",
                 "lib/ehos_web/live/logs_live.ex",
                 "lib/ehos_web/live/resources_live.ex",
                 "lib/ehos_web/plugs/deployment_parts.ex",
                 "lib/ehos_web/tls_transport.ex",
                 "lib/mix/tasks/ehos.release.file.ex",
                 # test/
                 "test/cluster/ehosctl_test.exs",
                 "test/cluster/local_ca_test.exs",
                 "test/support/cluster/browser_sign_in.exs",
                 "test/support/cluster/compute.exs",
                 "test/support/cluster/deployments.exs",
                 "test/support/cluster/ehosctl.exs",
                 "test/support/cluster/environment.exs",
                 "test/support/cluster/isolation.exs",
                 "test/support/cluster/landscape.exs",
                 "test/support/cluster/people_directory.exs",
                 "test/support/cluster/promotion.exs",
                 "test/support/cluster_case.ex",
                 "test/support/ehosctl.ex",
                 # tools/ehos_dev/
                 "lib/ehos/dev/chart.ex",
                 "lib/ehos/dev/cluster.ex",
                 "lib/ehos/dev/maturity.ex",
                 "lib/ehos/dev/server_check.ex",
                 "lib/mix/tasks/ehos.server.check.ex"
               ]
             }
           ]},
          {Ehos.Dev.Credo.PassThroughElse, []}
        ],
        disabled: [
          #
          # Checks scheduled for next check update (opt-in for now)
          {Credo.Check.Refactor.UtcNowTruncate, []},

          #
          # Controversial and experimental checks (opt-in, just move the check to `:enabled`
          #   and be sure to use `mix credo --strict` to see low priority checks)
          #
          {Credo.Check.Consistency.MultiAliasImportRequireUse, []},
          {Credo.Check.Consistency.UnusedVariableNames, []},
          {Credo.Check.Design.DuplicatedCode, []},
          {Credo.Check.Design.SkipTestWithoutComment, []},
          {Credo.Check.Readability.AliasAs, []},
          {Credo.Check.Readability.BlockPipe, []},
          {Credo.Check.Readability.ImplTrue, []},
          {Credo.Check.Readability.MultiAlias, []},
          {Credo.Check.Readability.NestedFunctionCalls, []},
          {Credo.Check.Readability.OneArityFunctionInPipe, []},
          {Credo.Check.Readability.OnePipePerLine, []},
          {Credo.Check.Readability.SeparateAliasRequire, []},
          {Credo.Check.Readability.SingleFunctionToBlockPipe, []},
          {Credo.Check.Readability.SinglePipe, []},
          {Credo.Check.Readability.Specs, []},
          {Credo.Check.Readability.StrictModuleLayout, []},
          {Credo.Check.Readability.WithCustomTaggedTuple, []},
          {Credo.Check.Refactor.ABCSize, []},
          {Credo.Check.Refactor.AppendSingleItem, []},
          {Credo.Check.Refactor.CondInsteadOfIfElse, []},
          {Credo.Check.Refactor.DoubleBooleanNegation, []},
          {Credo.Check.Refactor.FilterReject, []},
          {Credo.Check.Refactor.IoPuts, []},
          {Credo.Check.Refactor.MapMap, []},
          {Credo.Check.Refactor.ModuleDependencies, []},
          {Credo.Check.Refactor.NegatedIsNil, []},
          {Credo.Check.Refactor.PassAsyncInTestCases, []},
          {Credo.Check.Refactor.PipeChainStart, []},
          {Credo.Check.Refactor.RejectFilter, []},
          {Credo.Check.Refactor.VariableRebinding, []},
          {Credo.Check.Warning.LazyLogging, []},
          {Credo.Check.Warning.LeakyEnvironment, []},
          {Credo.Check.Warning.MapGetUnsafePass, []},
          {Credo.Check.Warning.MixEnv, []},
          {Credo.Check.Warning.UnsafeToAtom, []}
          # {Credo.Check.Warning.UnusedOperation, [{MyMagicModule, [:fun1, :fun2]}]}

          # {Credo.Check.Refactor.MapInto, []},

          #
          # Custom checks can be created using `mix credo.gen.check`.
          #
        ]
      }
    }
  ]
}
