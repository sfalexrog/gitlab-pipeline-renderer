import { renderPipeline, type PipelineInput } from '../dist/index.js'

const yaml = 'job: {script: echo}'
const push = { source: 'push', branch: 'main', yaml } as const
const mr = {
  source: 'merge_request_event',
  mergeRequest: { sourceBranch: 'feature', targetBranch: 'main' },
  yaml,
} as const
const events: PipelineInput[] = [push, mr, { source: 'schedule', tag: 'v1', yaml }]
events.map(renderPipeline)
// @ts-expect-error a branch push cannot also be a tag push
renderPipeline({ ...push, tag: 'v1' })
// @ts-expect-error an MR event needs MR data
renderPipeline({ ...push, source: 'merge_request_event' })
// @ts-expect-error a push cannot carry MR data
renderPipeline({ ...mr, source: 'push' })
