# GitLab pipeline source snapshot

[Vendor directory](../vendor/gitlab/) · [Refresh script](../scripts/vendor_gitlab.py) · [Upstream license](../vendor/gitlab/LICENSE)

The initial snapshot comes from [gitlab-org/gitlab at d0187d3a](https://gitlab.com/gitlab-org/gitlab/-/tree/d0187d3a45791e1e0f85670a375b1ef54250ad9e). This is newer than the [pipeline walkthrough](pipelines.md). For example, this revision uses [JobLookup](../vendor/gitlab/lib/gitlab/ci/pipeline/seed/job_lookup.rb) to find prerequisites across stages.

Each imported path below `vendor/gitlab/` is identical to its path in GitLab. For the current pin, substitute the contents of [REVISION](../vendor/gitlab/REVISION) and the relative file path into `https://gitlab.com/gitlab-org/gitlab/-/blob/<revision>/<path>`. Only `REVISION` and [SHA256SUMS](../vendor/gitlab/SHA256SUMS) are generated locally.

## Reading order

| Responsibility | Source | Upstream examples |
| --- | --- | --- |
| Creation sequence and dry runs | [CreatePipelineService](../vendor/gitlab/app/services/ci/create_pipeline_service.rb) | [Service specs](../vendor/gitlab/spec/services/ci/create_pipeline_service_spec.rb) |
| MR context | [MR entry point](../vendor/gitlab/app/services/merge_requests/create_pipeline_service.rb) | [MR specs](../vendor/gitlab/spec/services/merge_requests/create_pipeline_service_spec.rb) |
| Workflow and pipeline stages | [Chain](../vendor/gitlab/lib/gitlab/ci/pipeline/chain/) | [Chain specs](../vendor/gitlab/spec/lib/gitlab/ci/pipeline/chain/) |
| Parallel jobs and matrices | [Normalizer](../vendor/gitlab/lib/gitlab/ci/config/normalizer.rb) | [Normalizer specs](../vendor/gitlab/spec/lib/gitlab/ci/config/normalizer_spec.rb) |
| Job inclusion, attributes and needs | [Build seed](../vendor/gitlab/lib/gitlab/ci/pipeline/seed/build.rb) | [Build specs](../vendor/gitlab/spec/lib/gitlab/ci/pipeline/seed/build_spec.rb) |
| First matching rule | [Rules](../vendor/gitlab/lib/gitlab/ci/build/rules.rb) | [Clause specs](../vendor/gitlab/spec/lib/gitlab/ci/build/rules/) |
| Expression parsing | [Lexer gem](../vendor/gitlab/gems/gitlab-ci-config/) and [parser](../vendor/gitlab/lib/gitlab/ci/pipeline/expression/) | [Expression specs](../vendor/gitlab/spec/lib/gitlab/ci/pipeline/expression/) |
| Dependency graph validation | [Dag](../vendor/gitlab/lib/gitlab/ci/yaml_processor/dag.rb) | [Dag specs](../vendor/gitlab/spec/lib/gitlab/ci/yaml_processor/dag_spec.rb) |

This is a source snapshot for local preview development. The service still relies on GitLab's Rails models, project configuration, repositories and other application code. The YAML merge implementation, enterprise extensions, gem sibling dependencies and full Rails test environment are outside the selection. For preview behavior, follow the creation chain through `StopDryRun`. Later steps can persist a pipeline and trigger processing.

## Verify or refresh

Run from the project root with Python 3.9+ and curl.

```sh
python3 scripts/vendor_gitlab.py --check
python3 scripts/vendor_gitlab.py
```

The first command checks the revision and all file hashes offline. The second downloads scoped archives for `lib/gitlab/ci`, `spec/lib/gitlab/ci` and `gems/gitlab-ci-config`, plus the two services, their specs and the license as raw files. The script's `CI`, `SERVICES` and `selected()` define the selection. A repeated fetch at the same pin compares the resulting snapshot with the local manifest.

To upgrade, change `REVISION` in the script to a full upstream commit SHA and run the second command. The script checks the existing tree before replacing it with the staged download. Keep local adaptations outside the managed directory. Review the diff, especially the service sequence and newly introduced dependencies, then rerun verification and tests.

## Tests

With RSpec 3.13 available, run the unmodified upstream dependency graph spec from the project root.

```sh
rspec -I test/gitlab_dag vendor/gitlab/spec/lib/gitlab/ci/yaml_processor/dag_spec.rb
```

The [local helper](../test/gitlab_dag/fast_spec_helper.rb) supplies the validation exception, a fixture helper and a test spy normally provided by GitLab and Active Support. Use this load path only for this spec. The graph implementation comes directly from the snapshot.

For the Rails-dependent specs, use a configured GitLab development checkout at the pinned revision with its own test database, helpers and factories. Run in that checkout, for example,

```sh
bundle exec rspec spec/services/ci/create_pipeline_service_spec.rb \
  spec/lib/gitlab/ci/pipeline/seed spec/lib/gitlab/ci/build/rules_spec.rb
```
