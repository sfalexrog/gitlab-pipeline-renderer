# Local GitLab CI preview

A useful preview has two outputs. **Merged YAML** explains which definitions won. **The pipeline graph** shows which jobs GitLab would create for one event. Choose the event first because `include:rules` can change the merged YAML itself.

- [YAML expansion and line origins](merging.md) traces the merge and proposes a source map.
- [Pipeline creation and simulation](pipelines.md) traces job selection, dependencies and the limits of CI Lint.
- [Nested arrays in merged YAML](flattening.md) lists the GitLab entries that flatten arrays and the limits enforced in core.
- [TypeScript core package](../packages/core/README.md) includes the local renderer, event examples and packaging instructions.
- [Runtime and interface](runtime.md) explains Ruby versions, dry runs, decision traces and the WebAssembly smoke test.
- [Vendored pipeline source and specs](vendoring.md) covers the pinned snapshot, refresh script and local graph tests.

The implementation links pin GitLab’s [public mirror at d7b9a617](https://github.com/gitlabhq/gitlabhq/commit/d7b9a6176ab4e279465ba3ee09922cde2b74de47). This is a source reading of that revision. Check the version, feature flags and policies of the target instance before treating results as equivalent.

## Can a local tool import GitLab’s implementation?

Checked upstream GitLab at [d0187d3a](https://gitlab.com/gitlab-org/gitlab/-/commit/d0187d3a45791e1e0f85670a375b1ef54250ad9e) on 2026-12-22, a newer revision than the walkthroughs above. Neither complete operation was available as a standalone GitLab gem.

- **YAML merging** remains in the Rails application. [Config#build_config](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config.rb#L213-251) coordinates loading, includes, inheritance and references. Active Support provides the underlying hash merge. GitLab determines which documents and parents participate and in what order.
- **Pipeline creation** still runs through [Ci::CreatePipelineService](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/app/services/ci/create_pipeline_service.rb#L13-49) with GitLab project, repository and event context.
- **Expression tokenization** has been extracted. The [in-repository gitlab-ci-config gem](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/gems/gitlab-ci-config/README.md) contains the lexer, lexemes and tokens for expressions such as `$CI_COMMIT_BRANCH == "main"`. It can run independently of the Rails application. It does not select jobs or resolve includes. The [RubyGems release](https://rubygems.org/gems/gitlab-ci-config/versions/0.0.0) is a name reservation. To experiment with the lexer, use the source at a pinned revision.

## Worked example

Treat [example/](example/) as a repository root, with [.gitlab-ci.yml](example/.gitlab-ci.yml) and [base.yml](example/base.yml) side by side. The same files give these expected results under ordinary project settings. These are predictions from the rules, not captured GitLab runs.

| Scenario | First matching workflow rule | Expected graph |
| --- | --- | --- |
| Push to branch `feature/payments` | 3 | `verify` |
| Detached merge request from `feature/payments` to `main` | 1 | `verify → review` |
| Push tag `v1.2.0` | 2 | `verify → publish` (blocking manual job) |
| Push to branch `main` | None | Workflow filters out the pipeline |

Arrows point from prerequisite to dependent. The first two cases can both occur for one commit. The example deliberately allows both. Every selected pipeline has a `verify` job that prints `thorough short`. [Follow those values back to the source](merging.md#worked-source-map).

For a local tool, keep the source snapshot and event separate. Reuse parsed files across scenarios, then rerun conditional expansion and selection for each event. Compare the merged structure and the selected graph separately so a mismatch can be traced to the phase that caused it.
