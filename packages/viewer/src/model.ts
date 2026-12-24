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

// Use literal matches and original UTF-16 offsets, as expected by CodeMirror.
export function findMatches(text: string, query: string): number[] {
  if (!query) return []
  const literal = query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
  return Array.from(text.matchAll(new RegExp(literal, 'giu')), (hit) => hit.index)
}

const reserved = new Set([
  'stages',
  'types',
  'default',
  'workflow',
  'variables',
  'image',
  'services',
  'cache',
  'before_script',
  'after_script',
  'spec',
  'include',
])

export type ErrorPart = { text: string; job?: string }

// Only link names with a definition. Do not turn "build" into a link inside
// "build-image", or interpret YAML keys as HTML or regular expressions.
export function errorParts(message: string, index: Map<string, number>): ErrorPart[] {
  const spans: { start: number; end: number; name: string }[] = []
  const inWord = (c: string) => /[\p{L}\p{N}_.\/-]/u.test(c)
  for (const name of index.keys()) {
    if (!name || reserved.has(name)) continue
    let start = message.indexOf(name)
    while (start >= 0) {
      const end = start + name.length
      if (!inWord(message[start - 1] ?? '') && !inWord(message[end] ?? '')) spans.push({ start, end, name })
      start = message.indexOf(name, end)
    }
  }
  spans.sort((a, b) => a.start - b.start || b.end - a.end)
  const parts: ErrorPart[] = []
  let cursor = 0
  for (const { start, end, name } of spans) {
    if (start < cursor) continue
    if (start > cursor) parts.push({ text: message.slice(cursor, start) })
    parts.push({ text: name, job: name })
    cursor = end
  }
  if (cursor < message.length) parts.push({ text: message.slice(cursor) })
  return parts
}
