# Which GitLab CI arrays flatten?

This audit covers GitLab `d0187d3a`, the [vendored revision](vendoring.md). To repeat it in a GitLab checkout, run `rg 'ComposableArray|\.flatten' lib/gitlab/ci/config` and follow each entry's registrations and validators.

[ComposableArray#compose!](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/config/entry/composable_array.rb#L18-35) iterates over `[@config].flatten`. That preserves order, skips empty arrays and stops at mappings. GitLab can also validate the original input before or alongside composition. A subclass alone therefore doesn't guarantee that a nested list is valid.

## The nine CI subclasses

| GitLab class | YAML location | Behavior in the local preview |
| --- | --- | --- |
| [Rules](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/rules.rb) | Job and workflow `rules` | Evaluate in flattened order. Matched rule numbers start at one. |
| [Needs](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/needs.rb) | Job and rule `needs` | Resolve the effective list after applying the matching rule. An empty override clears dependencies. |
| [Caches](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/caches.rb) | Root, default and job `cache` | Accept a single mapping or compose a list of mappings. Keep `paths` flat. |
| [Services](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/services.rb) | Root, default and job `services` | Check each service independently, including its command list. |
| [Ports](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/ports.rb) | Image and service `ports` | Check integer or mapping entries. GitLab also [gates ports](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/imageable.rb) on `with_image_ports`. |
| [Includes](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/includes.rb) | Root `include` and `trigger:include` | Require root includes to be resolved. Check nested child include entries without fetching files. [Trigger](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/trigger.rb) retains the original include value. |
| [Include::Rules](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/include/rules.rb) | `include:rules` | [Include](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/include.rb) requires a flat array of mappings. Check that shape for child includes. |
| [Header::Includes](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/header/includes.rb) | `spec:include` | Resolve before rendering. |
| [Header::Input::Rules](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/header/input/rules.rb) | `spec:inputs:<name>:rules` | Interpolate inputs before rendering. |

## Explicit flattening and depth limits

[Stages](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/stages.rb) flattens the top-level stage list. [Commands](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/commands.rb) accepts a string or a nested list of strings for [job scripts](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/job.rb), root and default before/after scripts, [hooks.pre_get_sources_script](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/hooks.rb) and [service commands](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/service.rb).

These entries and [job rules](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/processable.rb) allow ten array levels. The [nested validator](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/config/entry/validators/nested_array_helpers.rb#L22-39) counts the outer array as level one. [Workflow rules](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/workflow.rb) and needs have no corresponding ten-level check.

For example, `stages: [[build], [test, [deploy]]]` becomes `[build, test, deploy]`. Inside a rule, `changes.paths` still requires a flat list. [Matrix](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/product/matrix.rb) and [matrix variables](https://gitlab.com/gitlab-org/gitlab/-/blob/d0187d3a45791e1e0f85670a375b1ef54250ad9e/lib/gitlab/ci/config/entry/product/variables.rb) use `flatten(1)` to inspect aliases during validation. Nested matrix rows remain invalid.

The [core implementation](../packages/core/src/config.ts) checks list shapes for the preview. It does not execute commands, model instance-specific limits or perform full GitLab schema validation. [Regression tests](../packages/core/test/render.test.mjs) cover ordering, inheritance, depth limits and mapping boundaries.
