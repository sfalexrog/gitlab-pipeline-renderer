import { parseDocument, isMap, isScalar } from 'yaml'
import type { PipelineEvent, PipelineInput } from '@gitlab-ci-yaml-merger/core'

export type Scenario = {
  id: string
  name: string
  options: PipelineEvent & Omit<PipelineInput, keyof PipelineEvent | 'yaml'>
}

export const examples: Scenario[] = [
  { id: 'branch', name: 'Branch push', options: { source: 'push', branch: 'main', defaultBranch: 'main' } },
  {
    id: 'mr',
    name: 'Merge request',
    options: {
      source: 'merge_request_event',
      mergeRequest: { sourceBranch: 'feature/login', targetBranch: 'main', iid: 42 },
      defaultBranch: 'main',
    },
  },
  { id: 'tag', name: 'Tag push', options: { source: 'push', tag: 'v1.0.0', defaultBranch: 'main' } },
]

// Use key offsets rather than a text search: job names can be quoted, repeated
// inside needs lists, or expanded by parallel and matrix declarations.
export function definitions(yaml: string) {
  const result = new Map<string, number>()
  const root = parseDocument(yaml, { logLevel: 'silent' }).contents
  if (isMap(root))
    for (const { key } of root.items) {
      if (isScalar(key) && key.range) result.set(String(key.value), key.range[0])
    }
  return result
}
export function jobPosition(index: Map<string, number>, name: string) {
  if (index.has(name)) return index.get(name)
  const parents = [...index.keys()].filter(
    (key) =>
      (name.startsWith(key + ': [') && name.endsWith(']')) ||
      (name.startsWith(key + ' ') && /^\d+\/\d+$/.test(name.slice(key.length + 1))),
  )
  return index.get(parents.sort((a, b) => b.length - a.length)[0])
}
