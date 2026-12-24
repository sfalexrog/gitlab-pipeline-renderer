# Pipeline preview runtime and interface

For the implemented offline preview API, see [packages/core](../packages/core/README.md). The Rails service and initial Wasm experiment below describe the reference behavior and earlier feasibility work.

## Ruby version

For the [vendored snapshot](vendoring.md), use GitLab’s [pinned Ruby 3.4.13](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/.ruby-version) for a reference installation. The [expression gem](../vendor/gitlab/gems/gitlab-ci-config/gitlab-ci-config.gemspec) declares Ruby >= 3.3. That constraint covers the gem alone. The snapshot has no independent runtime requirement for the entire pipeline service because it depends on the GitLab application.

## Calling the real generator

Inside a configured GitLab Rails process, with a project, authorized user and existing branch, the following follows [CI Lint](../vendor/gitlab/lib/gitlab/ci/lint.rb#L136-L149). This is a usage example, untested here.

```ruby
service = Ci::CreatePipelineService.new(project, user, ref: "feature/payments")
response = service.execute(:push, content: File.read(".gitlab-ci.yml"),
                           dry_run: true, ignore_skip_ci: true)
pipeline = response.payload
result = {
  errors: pipeline.error_messages.map(&:content),
  failure_reason: pipeline.failure_reason,
  merged_yaml: pipeline.config_metadata&.dig(:merged_yaml)&.call,
  jobs: pipeline.stages.flat_map do |stage|
    stage.statuses.map do |job|
      { name: job.name, stage: stage.name, when: job.when, allow_failure: job.allow_failure }
    end
  end
}
```

Inspect errors and failure reason before treating an empty list as a valid result. The service returns a [ServiceResponse](../vendor/gitlab/app/services/ci/create_pipeline_service.rb#L71-L143). The payload is an in-memory pipeline during dry run. Static lint stops before job selection. The [REST example](pipelines.md#check-a-prediction-against-gitlab) is the simplest way to get jobs from a local file with an existing server.

- [Content](../vendor/gitlab/lib/gitlab/ci/pipeline/chain/config/content.rb) takes a YAML string as an override. Use the original root for best fidelity. Already expanded YAML goes through compilation again, and earlier include decisions and origins are lost. Use a snapshot per scenario when includes depend on the event.
- A tag push also uses `:push`, with an actual tag ref. For an MR, follow [the MR service](../vendor/gitlab/app/services/merge_requests/create_pipeline_service.rb#L36-L48) to choose the project and ref, then use `service.execute(:merge_request_event, merge_request: mr, content: yaml, dry_run: true)`. The convenience MR service itself can create real pipelines.
- The constructor accepts `variables_attributes: [{key: "RUN_TESTS", value: "1"}]` and commit context such as `before:` and `after:`. Pass typed pipeline inputs separately via `execute(..., inputs: {...})`. Repository, project, permissions and MR data come from GitLab.
- For an extracted engine, [stages_attributes](../vendor/gitlab/lib/gitlab/ci/yaml_processor/result.rb) is a useful boundary between normalized configuration and job selection. Producing those attributes from YAML still requires configuration compilation.

## Explaining selections

Capture decisions during evaluation. A final job list cannot distinguish several matching rules that yield identical attributes. The selected stage resources omit rejected candidates.

1. Record the [workflow decision](../vendor/gitlab/lib/gitlab/ci/pipeline/chain/evaluate_workflow_rules.rb) once for the pipeline. If it stops creation, mark job rules unevaluated.
2. At [Rules#match_rule](../vendor/gitlab/lib/gitlab/ci/build/rules.rb) capture the first matching rule’s one-based index and the conditions evaluated by [Rule#matches?](../vendor/gitlab/lib/gitlab/ci/build/rules/rule.rb). Preserve short-circuiting. Record explicit never, no match and errors separately. The returned Result contains effects and errors but no matching rule identity.
3. At [Build#included?](../vendor/gitlab/lib/gitlab/ci/pipeline/seed/build.rb) associate the trace with the expanded job name, including legacy only/except or default decisions. Capture effective needs after rule overrides. Preserve the distinction between omitted needs and an empty list. Link rules to [source spans](merging.md#worked-source-map) if available. Avoid logging secret variable values.

For example, a **proposed** trace for the [tag scenario](README.md#worked-example) could be:

```json
{
  "workflow": { "matchedRule": 2, "decision": "create" },
  "jobs": [
    { "name": "verify", "stage": "test", "matchedRule": 1, "when": "on_success" },
    { "name": "publish", "stage": "deploy", "matchedRule": 1, "if": "$CI_COMMIT_TAG", "when": "manual", "allowFailure": false, "needs": ["verify"] }
  ],
  "excluded": [{ "name": "review", "reason": "no matching rule" }],
  "errors": []
}
```

## Ruby in WebAssembly

[The smoke test](../scripts/wasm-smoke.cjs) runs unmodified GitLab dependency ordering in [ruby.wasm](https://github.com/ruby/ruby.wasm). From the project root with npm and Node:

```sh
deps=$(mktemp -d)
npm install --prefix "$deps" --ignore-scripts @ruby/3.4-wasm-wasi@2.10.1 @ruby/wasm-wasi@2.10.1
NODE_PATH="$deps/node_modules" node scripts/wasm-smoke.cjs
```

Tested with Node 26.3.0. The package reported Ruby 3.4.1 and a 30,635,497-byte runtime including the standard library. JavaScript passes a YAML map of already selected job names to prerequisites as data. Ruby parses it and returns JSON. Both ordering and cycle rejection passed. This test does not process a CI file, evaluate rules or launch a browser.

For a shared TypeScript package, expose an async preview function accepting YAML, event context and repository facts. Keep the Ruby VM warm in a worker. Have TypeScript supply files, changed paths and comparison refs through host-specific APIs. [VS Code web extensions](https://code.visualstudio.com/api/extension-guides/web-extensions) run in a worker and can use `vscode.workspace.fs`. A browser app can accept an uploaded snapshot. Flag missing facts as unresolved. Never interpolate workspace YAML into Ruby code or execute job scripts.

The tested runtime lacks Active Support and RE2. The [pattern implementation](../vendor/gitlab/gems/gitlab-ci-config/lib/gitlab/ci/pipeline/expression/lexeme/pattern/regular_expression.rb) also depends on GitLab helpers. Test expression semantics, especially regex matching, before committing to this architecture. The full creation chain calls Rails services, validates permissions and accesses repository and database state. Packaging the interpreter alone cannot supply those dependencies.
