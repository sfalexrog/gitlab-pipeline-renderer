import test from 'node:test'
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { renderPipeline, pipelineSources } from '@gitlab-ci-yaml-merger/core'

const branch = { source: 'push', branch: 'feature/api' }
const mr = {
  source: 'merge_request_event',
  mergeRequest: { sourceBranch: 'feature/api', targetBranch: 'main', iid: 42 },
}
const tag = { source: 'push', tag: 'v1' }
const render = (config, event = branch) =>
  renderPipeline({ ...event, yaml: typeof config === 'string' ? config : JSON.stringify(config) })
const job = { script: 'echo ok' }
const scenario = String.raw`
workflow:
  rules:
    - if: '$CI_PIPELINE_SOURCE == "merge_request_event"'
    - if: '$CI_COMMIT_TAG'
    - if: '$CI_COMMIT_BRANCH =~ /^feature\//'
stages: [test, deploy]
verify:
  script: verify
  rules: [{when: on_success}]
deploy:
  stage: deploy
  needs: [verify]
  script: deploy
  rules:
    - if: '$CI_COMMIT_TAG'
      when: manual
    - if: '$CI_MERGE_REQUEST_TARGET_BRANCH_NAME == "main" && $CI_MERGE_REQUEST_IID == "42" && $CI_COMMIT_BRANCH == null'
`

test('branch, MR, tag and filtered workflows share a VM without leaking context', async () => {
  const [b, m, t, f] = await Promise.all(
    [branch, mr, tag, { ...branch, branch: 'main' }].map((e) => render(scenario, e)),
  )
  assert.deepEqual(b.errors, [])
  assert.deepEqual(
    [b, m, t].map((p) => p.workflow.matchedRule),
    [3, 1, 2],
  )
  assert.equal(b.excluded[0].decision.reason, 'no-match')
  assert.equal(m.jobs[1].decision.matchedRule, 2)
  assert.deepEqual(m.jobs[1].needs, ['verify'])
  assert.equal(t.jobs[1].when, 'manual')
  assert.equal(t.jobs[1].allowFailure, false)
  assert.equal(f.status, 'filtered')
  assert.deepEqual(f.jobs, [])
})

test('all known source names and runtime rejection of inconsistent inputs', async () => {
  assert.equal(pipelineSources.length, 19)
  for (const source of pipelineSources) {
    const event =
      source === 'merge_request_event'
        ? mr
        : source === 'external_pull_request_event'
          ? { source, externalPullRequest: mr.mergeRequest }
          : { source, branch: 'main' }
    const p = await render(
      { run: { ...job, rules: [{ if: `$CI_PIPELINE_SOURCE == "${source}"` }] } },
      event,
    )
    assert.equal(p.status, 'created', source)
  }
  for (const e of [
    { ...branch, tag: 'v1' },
    { ...branch, source: 'merge_request_event' },
    { ...mr, source: 'push' },
  ])
    assert.equal((await render({ run: job }, e)).status, 'error')
})

test('GitLab lexer, precedence, inputs, variable regex, RE2 rejection and recovery', async () => {
  const event = { ...branch, variables: { PATTERN: '/^FEATURE/i' }, inputs: { enabled: true } }
  const evaluate = (expression) => render({ check: { ...job, rules: [{ if: expression }] } }, event)
  assert.equal(
    (await evaluate('$CI_COMMIT_BRANCH =~ $PATTERN && ($[[ inputs.enabled ]] == true || $OTHER)'))
      .status,
    'created',
  )
  assert.equal((await evaluate('$CI_COMMIT_BRANCH !~ /api$/')).status, 'empty')
  assert.match((await evaluate('$CI_COMMIT_BRANCH =~ /(?=x)/')).errors[0], /regular expression/)
  assert.equal((await evaluate('($X')).status, 'error')
  assert.equal((await evaluate('$CI_COMMIT_TAG == null')).status, 'created')
})

test('workflow variables, first match, globs, missing facts and explicit never', async () => {
  const config = {
    workflow: { rules: [{ when: 'always', variables: { ROOT: 'src' } }] },
    test: {
      ...job,
      rules: [
        { if: '$ROOT', changes: ['$ROOT/**/*.{rb,ts}'], exists: { paths: ['.ci/*'] }, when: 'never' },
        { when: 'always' },
      ],
    },
  }
  assert.match((await render(config)).errors[0], /Missing repository data/)
  const skip = await render(config, {
    ...branch,
    changedFiles: ['src/hello.ts'],
    existingFiles: ['.ci/file'],
  })
  assert.deepEqual(skip.errors, [])
  assert.equal(skip.excluded[0].decision.reason, 'never')
  const run = await render(config, { ...branch, changedFiles: [] })
  assert.equal(run.jobs[0].decision.matchedRule, 2)
})

test('extends, aliases, matrix filtering, manual defaults, optional and overridden needs', async () => {
  const p = await render(`
.base: &base
  script: test
  variables: {RUN: "1"}
build:
  extends: .base
  stage: build
  parallel:
    matrix:
      - OS: [linux, mac]
  rules:
    - if: '$OS == "linux" && $RUN'
manual:
  <<: *base
  when: manual
  needs: []
deploy:
  script: deploy
  needs: [missing]
  rules:
    - when: always
      needs: ["build: [linux]", {job: missing, optional: true}]
`)
  assert.deepEqual(p.errors, [])
  assert.deepEqual(
    p.jobs.map((j) => j.name),
    ['build: [linux]', 'manual', 'deploy'],
  )
  assert.equal(p.jobs[1].allowFailure, true)
  assert.deepEqual(p.jobs[1].needs, [])
  assert.deepEqual(p.jobs[2].needs, ['build: [linux]'])
})

test('graph cycles, later stages, missing prerequisites, unsupported constructs and bad YAML give diagnostics', async () => {
  for (const [config, pattern] of [
    [{ a: { ...job, needs: ['b'] }, b: { ...job, needs: ['a'] } }, /topological sort/],
    [{ a: { ...job, needs: ['b'] }, b: { ...job, stage: 'deploy' } }, /later job/],
    [{ a: { ...job, needs: ['x'] } }, /missing job/],
    [{ include: 'other.yml' }, /merged/],
    ['a: [', /config/],
    ['a: !reference [.base]', /reference/],
    [{ a: { extends: 'a' } }, /extends/],
  ]) {
    const p = await render(config)
    assert.equal(p.status, 'error')
    assert.match(p.errors[0], pattern)
  }
})
test('MR default filtering and legacy refs', async () => {
  const p = await render({ plain: job, review: { ...job, only: ['merge_requests'] } }, mr)
  assert.equal(p.excluded[0].decision.reason, 'default-ref-filter')
  assert.equal(p.jobs[0].name, 'review')
})

test('browser bundle accepts a custom compiled runtime', async () => {
  const { createRenderer } = await import('../dist/browser.js')
  const module = await WebAssembly.compile(await readFile(new URL('../dist/ruby.wasm', import.meta.url)))
  const preview = await createRenderer(module)
  assert.equal(preview({ ...branch, yaml: scenario }).workflow.matchedRule, 3)
})

test('local needs expand parallel jobs and preserve stage ordering', async () => {
  const p = await render({
    release: { ...job, stage: 'deploy', needs: ['compile'] },
    compile: { ...job, stage: 'build', parallel: 2 },
  })
  assert.deepEqual(
    p.jobs.map((j) => j.name),
    ['compile 1/2', 'compile 2/2', 'release'],
  )
  assert.deepEqual(p.jobs[2].needs, ['compile 1/2', 'compile 2/2'])
  assert.equal(p.jobs[0].needs, undefined)
})

test('nested needs from merged references work in inherited jobs and rule overrides', async () => {
  const yaml = `
compile:
  stage: build
  script: make
  parallel: 2
lint:
  script: lint
.base:
  needs:
    - - compile
      - - { job: missing, optional: true }
    - lint
release:
  extends: .base
  stage: deploy
  script: publish
  rules:
    - if: '$CI_COMMIT_TAG'
      needs: [[[{ job: lint, artifacts: false }]]]
    - when: on_success
`
  const push = await render(yaml, branch)
  assert.deepEqual(push.errors, [])
  assert.deepEqual(push.jobs.at(-1).needs, ['compile 1/2', 'compile 2/2', 'lint'])
  const release = await render(yaml, tag)
  assert.deepEqual(release.errors, [])
  assert.deepEqual(release.jobs.at(-1).needs, ['lint'])
})

test('nested empty needs are explicit and nested required dependencies are validated', async () => {
  const result = await render({ a: job, b: { ...job, needs: [[[]]] } })
  assert.equal(result.jobs[0].needs, undefined)
  assert.deepEqual(result.jobs[1].needs, [])
  const invalid = await render({ a: { ...job, needs: [[['missing']]] } })
  assert.match(invalid.errors[0], /a needs missing job missing/)
})

test('untrusted YAML is data, and repeated calls do not leak variables', async () => {
  const config = { job: { script: 'exit 2', rules: [{ if: '$FLAG == "1"' }] } }
  assert.equal((await render(config, { ...branch, variables: { FLAG: '1' } })).status, 'created')
  assert.equal((await render(config)).status, 'empty')
  assert.equal((await render('job: !ruby/object:Kernel {}')).status, 'error')
})

test('merged rule references preserve branch, tag and MR rule order', async () => {
  const yaml = `
job-had-references:
  stage: build
  script: echo ok
  rules:
    - - if: "$CI_COMMIT_BRANCH"
      - if: "$CI_COMMIT_TAG"
        when: manual
    - if: '$CI_PIPELINE_SOURCE == "merge_request_event"'
`
  for (const [event, number, when] of [
    [branch, 1, 'on_success'],
    [tag, 2, 'manual'],
    [mr, 3, 'on_success'],
  ]) {
    const result = await render(yaml, event)
    assert.deepEqual(result.errors, [])
    assert.equal(result.jobs[0].decision.matchedRule, number)
    assert.equal(result.jobs[0].when, when)
  }
})

test('deeply nested inherited and workflow rules flatten without changing arrays in rules', async () => {
  const result = await render(
    {
      workflow: { rules: [[[{ if: '$CI_COMMIT_TAG' }]], [[{ if: '$CI_COMMIT_BRANCH' }]]] },
      '.base': {
        ...job,
        rules: [
          [{ if: '$SKIP', when: 'never' }, [[[{ changes: ['src/**', 'lib/*'], needs: ['compile'] }]]]],
          { when: 'never' },
        ],
      },
      compile: { ...job, stage: 'build' },
      verify: { extends: '.base' },
    },
    { ...branch, changedFiles: ['lib/test.rb'] },
  )
  assert.deepEqual(result.errors, [])
  assert.equal(result.workflow.matchedRule, 2)
  assert.equal(result.jobs[1].decision.matchedRule, 2)
  assert.deepEqual(result.jobs[1].decision.conditions.changes, ['src/**', 'lib/*'])
  assert.deepEqual(result.jobs[1].needs, ['compile'])
})

test('normalizing nested lists still rejects malformed rule values', async () => {
  for (const rules of [[[[42]]], { when: 'always' }, [[]]]) {
    const result = await render({ invalid: { ...job, rules } })
    assert.equal(result.status, 'error')
    assert.match(result.errors[0], /^invalid: /)
  }
})
