import test from 'node:test'
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { renderPipeline } from '@gitlab-ci-yaml-merger/core'
import { definitions, jobPosition, examples } from '../src/model.ts'

test('quoted YAML keys, comments and dependency references', () => {
  const yaml = '# deploy:\nother:\n  needs: [deploy]\n"deploy":\n  script: echo hi\n'
  const index = definitions(yaml)
  assert.equal(jobPosition(index, 'deploy'), yaml.indexOf('"deploy"'))
  assert.equal(jobPosition(index, 'other'), yaml.indexOf('other:'))
  assert.equal(jobPosition(index, 'missing'), undefined)
})
test('expanded job names locate the correct source definition', () => {
  const yaml = 'compile: {}\n"test: suite": {}\n"compile 1/3": {}\n'
  const index = definitions(yaml)
  assert.equal(jobPosition(index, 'compile 2/3'), 0)
  assert.equal(jobPosition(index, 'compile 1/3'), yaml.indexOf('"compile'))
  assert.equal(jobPosition(index, 'test: suite: [linux, arm64]'), yaml.indexOf('"test'))
})
test('example cases render in core and all job names have source locations', async () => {
  const yaml = await readFile(new URL('../src/example.yml', import.meta.url), 'utf8')
  const index = definitions(yaml)
  const expected = { branch: 'deploy-staging', mr: 'unit-tests', tag: 'deploy-production' }
  for (const { id, options } of examples) {
    const p = await renderPipeline({ ...options, yaml })
    assert.equal(p.status, 'created', p.errors.join(', '))
    assert.equal(p.jobs.at(-1).name, expected[id])
    for (const job of [...p.jobs, ...p.excluded]) assert.notEqual(jobPosition(index, job.name), undefined)
  }
})
