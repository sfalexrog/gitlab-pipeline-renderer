# @gitlab-ci-yaml-merger/core

Render an offline preview of a GitLab CI pipeline as structured data. No GitLab connection, installed Ruby, or job execution is required. The input is **one merged YAML document**. Resolve includes, custom references and configuration headers first, for the event being simulated.

## Use

```ts
import { renderPipeline } from '@gitlab-ci-yaml-merger/core'

const yaml = `
verify:
  script: run-tests
  rules:
    - when: on_success
publish:
  stage: deploy
  script: publish
  needs: [verify]
  rules:
    - if: '$CI_COMMIT_TAG =~ /^v[0-9]+/'
      when: manual
`

const pipeline = await renderPipeline({ yaml, source: 'push', tag: 'v1.0' })
console.log(pipeline.status, pipeline.jobs, pipeline.excluded, pipeline.errors)
```

With this tag, `publish` is a blocking manual job. Its `decision.matchedRule` is 1 and `needs` is `['verify']`. Change the event to a branch push to see `publish` in `excluded` with reason `no-match`.

### Events

Use exactly one ref shape. The 19 named sources in [GitLab’s enum](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/app/models/concerns/enums/ci/pipeline.rb) are exported as `pipelineSources`. Source names determine `CI_PIPELINE_SOURCE`. Supplying a source does not reproduce every server-side trigger or policy.

```ts
await renderPipeline({ yaml, source: 'push', branch: 'feature/api' })
await renderPipeline({ yaml, source: 'schedule', branch: 'main', defaultBranch: 'main' })
await renderPipeline({
  yaml, source: 'merge_request_event',
  mergeRequest: { sourceBranch: 'feature/api', targetBranch: 'main', iid: 42 },
  variables: { RUN_TESTS: '1' },
  existingFiles: ['package.json'],
  changedFiles: ['src/api.ts']
})
```

For external pull requests, use `source: 'external_pull_request_event'` and `externalPullRequest` with the same branch pair. Provide repository-relative paths without a leading slash. An omitted file list produces a diagnostic if that clause is evaluated. An empty list means no paths match. The caller computes diffs. Provide any additional project or predefined variables in `variables`. These take precedence over YAML values. `inputs` supplies scalar values to input expressions in conditions.

### Changes by path or regular expression

Use exactly one of `paths` or `regexp` in a `changes` mapping. Either accepts an optional `compare_to`. The short list form still works for globs. For example, this rule matches when at least one changed Markdown file is outside the documentation directory.

```yaml
check-markdown:
  script: check-markdown
  variables:
    DOCS_DIR: docs
  rules:
    - changes:
        compare_to: 'refs/heads/$CI_DEFAULT_BRANCH'
        regexp: '\A(?!$DOCS_DIR/).*\.md\z'
```

```ts
await renderPipeline({
  yaml, source: 'push', branch: 'feature/api', defaultBranch: 'main',
  changedFiles: ['docs/index.md'],
  changedFilesByRef: { 'refs/heads/main': ['README.md'] },
})
```

The renderer expands `$NAME`, `${NAME}` and `%NAME%` in the comparison ref, globs and regex, including nested variable values. Unknown references remain literal. The expanded ref selects an exact key in `changedFilesByRef`. Missing keys and rules without `compare_to` use `changedFiles`. An explicit empty array overrides the fallback. The renderer does not look up commits or compute a Git diff.

GitLab’s [changes matcher](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/build/rules/rule/clause/changes.rb) uses Ruby regular expressions, including lookahead. Write the pattern without slash delimiters. The [regexp guard](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/build/rules/rule/clause/regexp_matcher.rb) limits patterns to 255 characters after expansion. The raw pattern must also be valid and within the limit. The `if` expression operators still use RE2.

### Result

- `status` is `created`, `filtered` (workflow), `empty` (no usable pipeline), or `error` (see `errors`). Runtime asset loading failures reject the promise.
- `workflow`, `jobs[].decision` and `excluded[].decision` explain selection. Matched rules carry a one-based position and their original conditions. Positions refer to the expanded list. An excluded job with `no-match` had no successful rule. An explicit `never` records the matching rule.
- `stages` and `jobs` are in stage order. An absent `needs` implies stage ordering, an empty array permits an immediate start, and a populated array names prerequisites. Render edges from prerequisite to job. Timing, delay and failure policy are included. No scripts run.

## Runtime and packaging

The ESM package has Node and browser entries, TypeScript declarations and one adjacent `ruby.wasm` asset. RE2 Wasm and Ruby source are embedded in the JS entry points. The package bundles all execution dependencies. The primary Wasm asset is about 29 MiB uncompressed.

`renderPipeline` lazily initializes one VM per module. For a SPA or editor, keep it in a worker because evaluation after startup is synchronous. Serve the asset next to the browser entry, or provide your own WebAssembly module if the bundler relocates files. For example, with Vite:

```ts
import { createRenderer } from '@gitlab-ci-yaml-merger/core'
import wasmUrl from '@gitlab-ci-yaml-merger/core/ruby.wasm?url'

const response = await fetch(wasmUrl)
if (!response.ok) throw new Error('Ruby runtime unavailable')
const preview = await createRenderer(await WebAssembly.compile(await response.arrayBuffer()))
const result = preview({ yaml, source: 'push', branch: 'main' })
```

A VS Code extension can also read the packaged asset with its filesystem API and compile the bytes. Test the host's content security policy before deployment. The Emscripten bindings in re2-wasm use dynamic function construction, which some web extension hosts disallow.

## Nested arrays in merged YAML

The renderer flattens `stages` before ordering jobs and checking dependencies. For example, `stages: [[build, test], deploy]` produces the same order as `stages: [build, test, deploy]`. Stages, job rules and script commands accept up to ten array levels, counting the outer list. Workflow rules and needs have no equivalent ten-level check.

The preview also checks nested lists in scripts, hooks, caches, services, service commands, image and service ports, and child pipeline includes. Runner settings stay out of the graph. Flattening stops at each mapping, so fields such as `cache.paths` and `services[].entrypoint` still require flat lists.

The renderer flattens nested job and workflow rules in order after inheritance, following [GitLab’s Rules#value](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/rules.rb#L15-17) and its [nested rule specs](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/spec/lib/gitlab/ci/config/entry/rules_spec.rb#L109-138). A resolved reference can therefore contribute several consecutive rule numbers. Arrays within individual rule attributes stay intact.
The renderer also flattens the effective `needs` list after applying any `rules:needs` override, following [GitLab’s ComposableArray#compose!](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/config/entry/composable_array.rb#L18-28). For example, `needs: [[compile], [lint]]` becomes `needs: [compile, lint]`. Resolve raw `!reference` tags before supplying the document.

## Fidelity and scope

The build embeds GitLab’s [expression lexer](https://gitlab.com/gitlab-org/gitlab/-/tree/d0187d3a45791e1e0f85670a375b1ef54250ad9e/gems/gitlab-ci-config), parser, statement, first-match rules evaluator and DAG checker from the pinned source. TypeScript supplies event variables, job expansion, rule effects, stage ordering and needs resolution. A small Ruby adapter supplies missing helper methods and file predicates. `Gitlab::UntrustedRegexp` delegates compilation and matching to Google RE2 via the JavaScript Wasm bindings. Unsupported RE2 literal syntax produces an error.

The preview supports local extends, YAML anchors, workflow and job rules, simple legacy ref lists, local path globs, numeric parallelism, basic matrices, optional needs and rule-level needs. It implements a subset of GitLab. It does not perform full schema validation, general variable expansion outside changes clauses, repository access, include resolution, arbitrary input interpolation, matrix-specific needs, cross-project dependencies, downstream pipeline expansion or access and policy checks. Use GitLab to validate production decisions.

## Build from the repository root

```sh
npm ci
npm test
npm run build
npm pack -w packages/core
```

Install the resulting tarball in another project with `npm install /path/to/gitlab-ci-yaml-merger-core-0.0.1.tgz`. No source checkout is required by the consumer. The build uses esbuild and TypeScript, with pinned Ruby 3.4 WASI, Ruby JS interop and RE2 Wasm packages as build dependencies. Upstream notices and the GitLab revision are in `dist/licenses`.
