import test from 'node:test'
import assert from 'node:assert/strict'
import { renderPipeline } from '@gitlab-ci-yaml-merger/core'

const preview = (changes, options = {}) =>
  renderPipeline({
    source: 'push',
    branch: 'feature/api',
    defaultBranch: 'main',
    changedFiles: ['src/app.ts'],
    yaml: JSON.stringify({ check: { script: 'echo ok', rules: [{ changes }] } }),
    ...options,
  })

test('Ruby changes regexp supports negative lookahead and matches any changed path', async () => {
  const changes = { regexp: String.raw`\A(?!$DOCS_DIR/).*\.md\z` }
  const variables = { DOCS_DIR: 'docs' }
  for (const changedFiles of [[], ['docs/new.md', 'src/app.ts']]) {
    assert.equal((await preview(changes, { variables, changedFiles })).status, 'empty')
  }
  const p = await preview(changes, { variables, changedFiles: ['docs/new.md', 'README.md'] })
  assert.equal(p.status, 'created', p.errors.join())
  assert.deepEqual(p.jobs[0].decision.conditions.changes, changes)
})

test('compare_to expands nested variables and selects a ref-specific diff, including empty lists', async () => {
  const changes = { regexp: '^${DIR}/%NAME%\\.ts$', compare_to: 'refs/heads/$BASE' }
  const options = {
    variables: { DIR: '$ROOT', ROOT: 'lib', NAME: 'util', BASE: '${CI_DEFAULT_BRANCH}' },
    changedFilesByRef: { 'refs/heads/main': ['lib/util.ts'], stable: [] },
  }
  const p = await preview(changes, options)
  assert.equal(p.status, 'created', p.errors.join())
  assert.deepEqual(p.jobs[0].decision.conditions.changes, changes)
  assert.equal((await preview({ paths: ['src/*'], compare_to: 'stable' }, options)).status, 'empty')
  assert.equal((await preview({ paths: ['src/*'], compare_to: 'other' }, options)).status, 'created')
  assert.equal((await preview({ regexp: '^src/', compare_to: 'main' })).status, 'created')
  assert.equal(
    (
      await preview(
        { paths: ['$DIR/*'], compare_to: 'refs/heads/main' },
        { ...options, changedFiles: undefined },
      )
    ).status,
    'created',
  )
})

test('workflow and job changes evaluate independently using their own variables', async () => {
  const yaml = `
workflow:
  rules:
    - changes:
        compare_to: '$CI_DEFAULT_BRANCH'
        regexp: '^src/'
test:
  parallel:
    matrix:
      - COMPONENT: [api, ui]
  script: test
  rules:
    - changes:
        regexp: '^src/$COMPONENT/'
`
  const p = await preview(null, { yaml, changedFiles: ['src/api/a.ts'] })
  assert.deepEqual(p.errors, [])
  assert.deepEqual(
    p.jobs.map((j) => j.name),
    ['test: [api]'],
  )
  assert.deepEqual(
    p.excluded.map((j) => j.name),
    ['test: [ui]'],
  )
  assert.equal((await preview(null, { yaml, changedFilesByRef: { main: [] } })).status, 'filtered')
})

test('invalid changes and guarded raw patterns give job-specific diagnostics', async () => {
  for (const [changes, expected] of [
    [{ regexp: 'a', paths: ['a'] }, /exactly one/],
    [{ compare_to: 'main' }, /exactly one/],
    [{ regexp: 42 }, /regexp must be a string/],
    [{ paths: ['a'], compare_to: 1 }, /compare_to must be a string/],
    [{ regexp: '[' }, /regexp is invalid/],
    [{ regexp: 'a{1001}' }, /regexp is invalid/],
    [{ regexp: 'a'.repeat(256) }, /regexp is too long/],
  ]) {
    const p = await preview(changes, { changedFiles: [] })
    assert.equal(p.status, 'error')
    assert.match(p.errors[0], /^check: /)
    assert.match(p.errors[0], expected)
  }
})

test('expanded patterns are guarded and errors do not echo variable values', async () => {
  for (const [PATTERN, expected] of [
    ['[private', /invalid after variable expansion/],
    ['a'.repeat(256), /too long/],
    ['$PATTERN', /Circular variable reference/],
  ]) {
    const p = await preview({ regexp: '$PATTERN' }, { variables: { PATTERN } })
    assert.equal(p.status, 'error')
    assert.match(p.errors[0], expected)
    assert.ok(!p.errors[0].includes(PATTERN))
  }
})

test('missing repository data is distinct from a diff with no changed files', async () => {
  const changes = { regexp: '^lib/', compare_to: 'main' }
  const p = await preview(changes, { changedFiles: undefined })
  assert.match(p.errors[0], /Missing repository data/)
  assert.equal((await preview(changes, { changedFiles: [] })).status, 'empty')
})
