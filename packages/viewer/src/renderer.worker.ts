import { renderPipeline, pipelineSources, type PipelineInput } from '@gitlab-ci-yaml-merger/core'

self.postMessage({ sources: pipelineSources })
self.onmessage = async ({ data }: { data: { id: number; input: PipelineInput } }) => {
  try {
    self.postMessage({ id: data.id, result: await renderPipeline(data.input) })
  } catch (error) {
    self.postMessage({ id: data.id, error: String(error) })
  }
}
