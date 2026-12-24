# From event to pipeline graph

[Ci::CreatePipelineService::SEQUENCE](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/app/services/ci/create_pipeline_service.rb#L13-L49) is the ordered list of steps GitLab runs on the server. For a preview, follow it through `Populate`. Later steps persist the pipeline and initiate processing. Job execution is outside this trace.

## What determines the graph?

1. **Build the event context.** [Chain::Build](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/chain/build.rb#L8-L24) sets source, project, ref, tag flag, SHAs, user and associations such as a merge request or schedule. Permission, repository, policy and skip checks can stop creation before YAML evaluation.
2. **Compile the configuration.** [Content](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/chain/config/content.rb#L11-L30) obtains the project configuration. [Process](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/chain/config/process.rb#L11-L41) calls [YamlProcessor#execute](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/yaml_processor.rb#L20-L43) for [expansion](merging.md) and validation. The [normalizer](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/normalizer.rb#L14-L62) expands parallel jobs and adjusts dependency names. [Logical checks](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/yaml_processor.rb#L65-L164) cover stages, dependencies and needs, including alternatives in rules. Static lint can stop here.
3. **Decide whether to create a pipeline.** [EvaluateWorkflowRules](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/chain/evaluate_workflow_rules.rb#L11-L69) uses a global context and default `always`. A failed workflow normally stops creation. Policy pipelines can change that outcome. [Seed](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/chain/seed.rb#L66-L89) combines workflow variables with root variables for job evaluation.
4. **Select jobs.** [Result#stages_attributes](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/yaml_processor/result.rb#L42-L49) groups candidates by stage. [Seed::Pipeline](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/seed/pipeline.rb#L46-L59) and [Seed::Stage](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/seed/stage.rb#L13-L59) build candidate jobs and keep nonempty stages. [Seed::Build#included?](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/seed/build.rb#L44-L55) chooses job rules or the legacy `only`/`except` path. Preserve GitLab’s defaults for jobs without explicit rules, especially in MR scenarios.
5. **Validate selected dependencies and populate.** [Seed::Build#needs_errors](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/seed/build.rb#L115-L143) checks required jobs against selected names in earlier stages and the same stage. [Populate](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/chain/populate.rb#L12-L35) attaches stages and handles empty results. The service reaches `StopDryRun` before `Create`. Report configuration errors, workflow rejection and zero matching jobs separately.

### Why a job appears

[Rules#match_rule](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/build/rules.rb#L35-L59) stops at the first match. [Rule#matches?](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/build/rules/rule.rb#L26-L28) requires all clauses in that rule to pass.

```ruby
@rule_list.find { |rule| rule.matches?(pipeline, context) }
```

When a rules list is present, no match yields `never`. A matching `when: never` also excludes the job. Preserve parse errors and record the winning rule’s file and line. [Rule attributes](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/build/rules.rb#L8-L28) can change `when`, `allow_failure`, `needs` and more. [Seed::Build](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/pipeline/seed/build.rb#L178-L201) applies the result in job context. See the [upstream job selection tests](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/spec/lib/gitlab/ci/pipeline/seed/build_spec.rb#L51-L110).

## Scenario inputs for a local preview

| Event | `CI_PIPELINE_SOURCE` | Context to model |
| --- | --- | --- |
| Branch push | `push` | `CI_COMMIT_BRANCH=feature/payments`, previous and current commits, no tag |
| Tag push | `push` | `CI_COMMIT_TAG=v1.2.0`, tagged commit, no branch variable |
| Detached merge request | `merge_request_event` | MR IID, source and target branches and projects, MR diff, no branch or tag variable |

Use [GitLab’s predefined variable availability](https://docs.gitlab.com/ci/variables/predefined_variables/) to distinguish unset from empty values and pre-pipeline from job-only data. Include project settings, available variables and inputs in the scenario. Keep secret values out of saved traces.

[MergeRequests::CreatePipelineService](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/app/services/merge_requests/create_pipeline_service.rb#L36-L48) passes the actual MR to the pipeline service. [Project and ref selection](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/app/services/merge_requests/create_pipeline_service.rb#L78-L104) also depends on permissions and fork settings.

```ruby
.execute(:merge_request_event, merge_request: merge_request)
```

A variable override alone cannot reproduce this context. For [if](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/build/rules/rule/clause/if.rb), use GitLab expression semantics. For [exists](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/build/rules/rule/clause/exists.rb), supply the correct repository tree and ref. For [changes](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/build/rules/rule/clause/changes.rb#L16-L48), supply the comparison base, including `compare_to` where present. GitLab distinguishes a missing modified-path list from an empty list. If the simulator lacks repository data, show an unresolved decision instead of assuming an empty diff.

### Rendering

Group selected jobs by stage and draw directed edges for effective local `needs` after matrix expansion and rule overrides. Distinguish [stage ordering and explicit dependencies](https://docs.gitlab.com/ci/yaml/needs/). Omitted `needs` uses stage ordering. Explicit `needs: []` allows immediate scheduling. Drop an optional edge when its target is absent and flag a missing required target. Show manual or delayed jobs as selected with their timing and failure policy. Keep excluded jobs in a separate explanation view.

## Check a prediction against GitLab

[CI Lint’s simulation](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/lint.rb#L136-L149) invokes the real creation service using this call.

```ruby
.execute(:push, ignore_skip_ci: true, dry_run: true, content: content)
```

The [project CI Lint API](https://docs.gitlab.com/api/lint/) accepts a branch or tag ref. To compare a local root file against an existing project, set `GITLAB_URL` to the instance base URL, `PROJECT_ID` to its numeric ID and `GITLAB_TOKEN` to an authorized token. Run from the repository root with `jq` and `curl`. This sends the root YAML to that instance. Included local files must already exist at the selected repository revision.

```sh
jq -n --rawfile content .gitlab-ci.yml --arg ref feature/payments \
  '{content: $content, ref: $ref, dry_run: true, include_jobs: true}' |
  curl --silent --show-error --fail-with-body \
    --header "PRIVATE-TOKEN: $GITLAB_TOKEN" \
    --header 'Content-Type: application/json' \
    --data-binary @- "$GITLAB_URL/api/v4/projects/$PROJECT_ID/ci/lint" |
  jq '{valid, errors, warnings, merged_yaml, includes, jobs}'
```

Compare job names, stages, `when` and `allow_failure`. The [dry-run job serializer](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/lint.rb#L193-L209) omits `needs`, so check edges separately. For MR behavior, use an existing MR pipeline at the same revision or a GitLab test fixture with a real MR object. For offline regression tests, save sanitized expected results alongside the event, revision, include snapshots and GitLab version.
