import { runtime, type Runtime } from './runtime.js'
import { render } from './render.js'
import type { PipelineInput, PipelineResult } from './types.js'
export * from './types.js'

/** Reuse a single VM. Pass a precompiled module for custom asset loaders. */
export async function createRenderer(module?: WebAssembly.Module) {
  const call = await runtime(module)
  return (input: PipelineInput): PipelineResult => render(call, input)
}

let shared: Promise<Runtime> | undefined
export async function renderPipeline(input: PipelineInput): Promise<PipelineResult> {
  shared ??= runtime().catch((error) => {
    shared = undefined
    throw error
  })
  return render(await shared, input)
}
