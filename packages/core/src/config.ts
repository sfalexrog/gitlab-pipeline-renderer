import { pipelineSources, type PipelineInput } from './types.js'

export type MapValue = Record<string, unknown>
export function mapping(value: unknown, name: string): MapValue {
  if (!value || typeof value !== 'object' || Array.isArray(value))
    throw new Error(`${name} must be a mapping`)
  return value as MapValue
}
export function list(value: unknown, name: string): string[] {
  if (!Array.isArray(value) || !value.every((x) => typeof x === 'string'))
    throw new Error(`${name} must be a list of strings`)
  return value
}

// ComposableArray descends through arrays only. Each mapping starts a new
// validation context (e.g. cache.paths is flat even when cache is nested).
export function entries(value: unknown, name: string, maxDepth = Infinity): unknown[] {
  if (!Array.isArray(value)) throw new Error(`${name} must be an array`)
  const result: unknown[] = []
  function visit(items: unknown[], depth: number) {
    if (depth > maxDepth) throw new Error(`${name} exceeds ${maxDepth} levels of nesting`)
    for (const item of items) {
      if (Array.isArray(item)) visit(item, depth + 1)
      else result.push(item)
    }
  }
  visit(value, 1)
  return result
}

function commands(value: unknown, name: string) {
  if (value == null || typeof value === 'string') return
  list(entries(value, name, 10), name)
}

function validateImageLists(image: MapValue, name: string) {
  if (image.entrypoint != null) list(image.entrypoint, `${name}.entrypoint`)
  if (image.ports != null) {
    for (const port of entries(image.ports, `${name}.ports`)) {
      if (!Number.isInteger(port)) mapping(port, `${name}.ports`)
    }
  }
}

// Runner settings are checked here but aren't part of the returned graph.
export function validateConfigLists(config: MapValue, scope: 'root' | 'default' | 'job') {
  if (scope === 'job') {
    commands(config.script, 'script')
    // Child pipelines aren't loaded. GitLab composes the include list, but
    // Entry::Include validates the original rules as an array of mappings.
    if (obj(config.trigger) && Array.isArray(config.trigger.include)) {
      for (const item of entries(config.trigger.include, 'trigger.include')) {
        if (typeof item === 'string') continue
        const rules = mapping(item, 'trigger.include').rules
        if (rules == null) continue
        if (!Array.isArray(rules)) throw new Error('trigger.include.rules must be an array')
        for (const rule of rules) mapping(rule, 'trigger.include.rules')
      }
    }
  }
  if (scope !== 'root' && obj(config.hooks))
    commands(config.hooks.pre_get_sources_script, 'hooks.pre_get_sources_script')
  commands(config.before_script, 'before_script')
  commands(config.after_script, 'after_script')
  if (config.cache != null) {
    const caches = obj(config.cache) ? [config.cache] : entries(config.cache, 'cache')
    for (const cache of caches) {
      const paths = mapping(cache, 'cache').paths
      if (paths != null) list(paths, 'cache.paths')
    }
  }
  if (obj(config.image)) validateImageLists(config.image, 'image')
  if (config.services != null) {
    for (const item of entries(config.services, 'services')) {
      if (item == null || typeof item === 'string') continue
      const service = mapping(item, 'services')
      validateImageLists(service, 'services')
      commands(service.command, 'services.command')
    }
  }
}

export function variables(value: unknown): Record<string, string> {
  return Object.fromEntries(
    Object.entries(mapping(value ?? {}, 'variables')).map(([key, item]) => {
      const v = item && typeof item === 'object' ? mapping(item, key).value : item
      if (v === undefined || (v !== null && typeof v === 'object'))
        throw new Error(`Invalid variable ${key}`)
      return [key, String(v ?? '')]
    }),
  )
}

export function eventVariables(input: PipelineInput): Record<string, string> {
  const { source, branch, tag, mergeRequest: mr, externalPullRequest: pr } = input
  if (!pipelineSources.includes(source)) throw new Error('Unknown pipeline source')
  if (
    [branch, tag, mr, pr].filter((v) => v !== undefined).length !== 1 ||
    (source === 'merge_request_event') !== !!mr ||
    (source === 'external_pull_request_event') !== !!pr
  )
    throw new Error('Provide exactly one ref matching the pipeline source')
  const request = mr ?? pr
  const ref = branch ?? tag ?? request?.sourceBranch
  if (!ref || typeof ref !== 'string' || (request && !request.targetBranch))
    throw new Error('Missing ref or target branch')
  const vars: Record<string, string> = {
    CI: 'true',
    GITLAB_CI: 'true',
    CI_PIPELINE_SOURCE: source,
    CI_COMMIT_REF_NAME: ref,
    CI_COMMIT_REF_SLUG: ref
      .toLowerCase()
      .replace(/[^a-z0-9]/g, '-')
      .slice(0, 63)
      .replace(/^-+|-+$/g, ''),
  }
  if (input.defaultBranch) vars.CI_DEFAULT_BRANCH = input.defaultBranch
  if (branch) vars.CI_COMMIT_BRANCH = branch
  if (tag) vars.CI_COMMIT_TAG = tag
  if (request) {
    const prefix = mr ? 'CI_MERGE_REQUEST' : 'CI_EXTERNAL_PULL_REQUEST'
    vars[prefix + '_SOURCE_BRANCH_NAME'] = request.sourceBranch
    vars[prefix + '_TARGET_BRANCH_NAME'] = request.targetBranch
    if (request.iid != null) vars[prefix + '_IID'] = String(request.iid)
    if (mr) vars.CI_MERGE_REQUEST_EVENT_TYPE = mr.eventType ?? 'detached'
  }
  return vars
}

const globals = new Set([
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

function obj(v: unknown): v is MapValue {
  return !!v && typeof v === 'object' && !Array.isArray(v)
}

function overlay(base: MapValue, child: MapValue): MapValue {
  const merged: MapValue = Object.assign(Object.create(null), base)
  for (const [key, value] of Object.entries(child)) {
    const prev = Object.hasOwn(base, key) ? base[key] : undefined
    merged[key] = obj(prev) && obj(value) ? overlay(prev, value) : value
  }
  return merged
}

export function jobs(config: MapValue) {
  const cache = new Map<string, MapValue>()
  function expand(name: string, stack: string[]): MapValue {
    if (stack.includes(name) || stack.length > 11) throw new Error(`Invalid extends chain: ${name}`)
    if (!Object.hasOwn(config, name)) throw new Error(`Unknown parent: ${name}`)
    if (cache.has(name)) return cache.get(name)!
    const job = mapping(config[name], name)
    const parents = typeof job.extends === 'string' ? [job.extends] : list(job.extends ?? [], 'extends')
    const inherited = parents.reduce(
      (base, parent) => overlay(base, expand(parent, [...stack, name])),
      {},
    )
    const merged = overlay(inherited, job)
    cache.set(name, merged)
    return merged
  }
  return Object.keys(config)
    .filter((key) => !key.startsWith('.') && !globals.has(key))
    .map((name) => ({ name, config: expand(name, []) }))
}

export function instances(name: string, parallel: unknown) {
  if (parallel == null) return [{ name, vars: {} }]
  const numeric = typeof parallel === 'number'
  const rows: Record<string, string>[] = []
  if (numeric) {
    if (!Number.isInteger(parallel) || parallel < 1 || parallel > 200)
      throw new Error('Invalid parallel count')
    for (let i = 0; i < parallel; i++) rows.push({})
  } else {
    const matrix = mapping(parallel, 'parallel').matrix
    if (!Array.isArray(matrix)) throw new Error('Expected parallel:matrix')
    for (const entry of matrix) {
      let product: Record<string, string>[] = [{}]
      for (const [key, raw] of Object.entries(mapping(entry, 'matrix row'))) {
        const values = Array.isArray(raw) ? raw : [raw]
        if (product.length * values.length > 200 || !values.length)
          throw new Error('Invalid matrix size')
        if (!values.every((v) => typeof v === 'string' || typeof v === 'number'))
          throw new Error('Unsupported matrix value')
        product = product.flatMap((row) => values.map((value) => ({ ...row, [key]: String(value) })))
      }
      rows.push(...product)
      if (rows.length > 200) throw new Error('Matrix exceeds 200 jobs')
    }
    if (!rows.length) throw new Error('Empty matrix')
  }
  return rows.map((row, index) => ({
    name: numeric
      ? `${name} ${index + 1}/${rows.length}`
      : `${name}: [${Object.values(row).join(', ')}]`,
    vars: { ...row, CI_NODE_INDEX: String(index + 1), CI_NODE_TOTAL: String(rows.length) },
  }))
}
