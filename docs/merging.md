# How GitLab merges CI YAML

Start at [Gitlab::Ci::Config#build_config](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config.rb#L209-L247). Two operations use deep merge. **Includes** combine files first. **Extends** combines definitions in the resulting document. GitLab resolves custom tags after both operations.

## Execution order

1. **Load each document.** [Yaml::Loader](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/yaml/loader.rb#L10-L65) registers `!reference` with Psych, accepts up to two YAML documents (header and body) and invokes the input interpolator. Keep anchors and aliases local to each file. Record original spans before interpolation changes values or keys.
2. **Select includes.** [External::Mapper](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/external/mapper.rb#L36-L50) normalizes locations, filters, expands locations and variables, matches file types and verifies them. [Include rules](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/external/rules.rb#L23-L45) use the first match. With a rules list, no match excludes the file. Record skipped includes to explain missing jobs.
3. **Recurse and merge.** [File::Base](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/external/file/base.rb#L224-L245) calls the processor again with the included file’s context. [Local files](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/external/file/local.rb#L61-L77) come from repository blobs at a SHA. Track project and revision at every hop. A nested local path can belong to another project.
4. **Apply inheritance.** [Extendable](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/extendable.rb#L10-L25) works on a copy. [Entry#extend!](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/extendable/entry.rb#L38-L89) recursively expands parents in list order, rejects unknown or invalid bases, cycles and excessive depth, then overlays the child. A later parent wins collisions with an earlier one. A child can use a hidden template defined in another file.
5. **Resolve tags and stages.** The [resolver](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/yaml/tags/resolver.rb#L19-L40) walks maps and arrays and delegates to [Reference](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/yaml/tags/reference.rb). The facade can then inject edge stages. [Root composition](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config.rb#L62-L75) builds configuration entries. Inspect [job keyword inheritance](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/entry/job.rb#L85-L137) separately when explaining `default` and `inherit`. A job’s own keyword takes precedence over a default for that keyword.

## The two merge points

[External::Processor#perform](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/external/processor.rb#L24-L62) validates the selected files, merges them in order, applies the declaring file last and removes `include`. There is an early return with the original values when the file list is empty. These are the two writes, with instrumentation omitted.

```ruby
@content.deep_merge!(file.to_hash)
# After the loop
@content.deep_merge!(@values)
```

[Entry#extend!](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config/extendable/entry.rb#L85-L88) applies the same precedence to parents and child.

```ruby
merged = {}
base_hashes!.each { |h| merged.deep_merge!(h) }

@context[key] = merged.deep_merge!(value)
```

For a key present on both sides, recurse only when both values are maps. Otherwise replace the entire earlier value, including any sequence. A new `script` or `rules` array replaces every earlier element. An empty map preserves existing map entries. An explicit null replaces the map, subject to subsequent validation. See [GitLab’s merge examples](https://docs.gitlab.com/ci/yaml/includes/#merge-method-for-include) and the [processor regression tests](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/spec/lib/gitlab/ci/config/external/processor_spec.rb#L184-L245).

## Worked source map

[Config#metadata](https://github.com/gitlabhq/gitlabhq/blob/d7b9a6176ab4e279465ba3ee09922cde2b74de47/lib/gitlab/ci/config.rb#L183-L189) returns include metadata and serializes the expanded hash on demand.

```ruby
merged_yaml: -> { @config&.deep_stringify_keys&.to_yaml }
```

This serialization has no per-line origin field. Comments, layout and identical repeated values make a text diff unreliable. In the [example](README.md#worked-example), a projection of the expanded job looks like this, omitting `extends` and `rules` for brevity.

```yaml
verify:
  image: alpine:3.21
  variables:
    MODE: thorough
    REPORT: short
  script:
    - echo "$MODE $REPORT"
```

| Output path | Winning value location | Explanation |
| --- | --- | --- |
| `verify.image` | [base.yml line 2](example/base.yml#L2) | Inherited via `extends` on line 10 |
| `verify.variables.MODE` | [base.yml line 12](example/base.yml#L12) | Child overrides `fast` on line 4 |
| `verify.variables.REPORT` | [base.yml line 5](example/base.yml#L5) | Sibling survives recursive merge |
| `verify.script[0]` | [root line 14](example/.gitlab-ci.yml#L14) | Root adds the child script, replacing the parent sequence on lines 6–7 during inheritance |

### Proposed local implementation

- Parse each file into syntax nodes with key and value spans. Identify each occurrence by project, commit or working-tree digest, path, document, include chain and input set. A file can be included twice with different inputs.
- Carry a parallel tree of origins during expansion. On replacement, discard stale child paths and retain the displaced subtree as history. On map merge, preserve unaffected leaves and collect contributors for the container.
- For references, aliases and interpolation, retain both the use site and the definition or supplied input. Mark generated values explicitly. A map heading like `verify:` can have several contributors.
- Emit YAML while recording output ranges for each node, or reparse the emitted YAML and join by key path and sequence index. Map multiline scalars to their full source span. Let a click show the winning location first, then the chain of overrides. Compare parsed values against GitLab’s `merged_yaml` independently of formatting.
