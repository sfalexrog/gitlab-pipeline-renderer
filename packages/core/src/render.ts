import {
  entries,
  validateConfigLists,
  eventVariables,
  jobs,
  instances,
  list,
  mapping,
  variables,
  type MapValue,
} from './config.js'
import type { Runtime } from './runtime.js'
import type { ChangesCondition, Decision, Job, PipelineInput, PipelineResult } from './types.js'

const timing = new Set(['always', 'never', 'manual', 'delayed', 'on_success', 'on_failure'])
const ruleKeys = new Set([
  'if',
  'changes',
  'exists',
  'when',
  'allow_failure',
  'needs',
  'variables',
  'start_in',
  'interruptible',
  'auto_cancel',
])
function changesCondition(value: unknown): ChangesCondition {
  const obj = Array.isArray(value) ? { paths: value } : mapping(value, 'rules:changes')
  if (Object.keys(obj).some((k) => !['paths', 'regexp', 'compare_to'].includes(k)))
    throw new Error('Unsupported rules:changes key')
  if ('paths' in obj === 'regexp' in obj)
    throw new Error('rules:changes must use exactly one of paths or regexp')
  const base = obj.compare_to
  if (base !== undefined && typeof base !== 'string')
    throw new Error('rules:changes:compare_to must be a string')
  if ('regexp' in obj) {
    if (typeof obj.regexp !== 'string') throw new Error('rules:changes:regexp must be a string')
    return base === undefined ? { regexp: obj.regexp } : { regexp: obj.regexp, compare_to: base }
  }
  const paths = list(obj.paths, 'rules:changes:paths')
  if (paths.length > 50) throw new Error('rules:changes supports at most 50 paths')
  return base === undefined ? paths : { paths, compare_to: base }
}

function rule(value: unknown) {
  const spec = mapping(value, 'rule')
  const conditions: NonNullable<Decision['conditions']> = {}
  for (const key of Object.keys(spec)) {
    if (!ruleKeys.has(key)) throw new Error(`Unsupported rule keyword: ${key}`)
  }
  if ('if' in spec) {
    if (typeof spec.if !== 'string') throw new Error('Expected a string for rules:if')
    conditions.if = spec.if
  }
  if ('changes' in spec) conditions.changes = changesCondition(spec.changes)
  if ('exists' in spec) {
    const obj = Array.isArray(spec.exists) ? { paths: spec.exists } : mapping(spec.exists, 'exists')
    if (Object.keys(obj).some((k) => k !== 'paths'))
      throw new Error('Only local paths supported for rules:exists')
    conditions.exists = list(obj.paths, 'exists')
  }
  if (!Object.keys(conditions).length && !('when' in spec))
    throw new Error('Rule needs a condition or when')
  if ('when' in spec && !timing.has(String(spec.when))) throw new Error('Invalid rule timing')
  return { conditions, spec }
}

type Selection = { decision: Decision; when: string; attributes: MapValue }
function select(
  call: Runtime,
  input: PipelineInput,
  config: MapValue,
  vars: MapValue,
  workflow = false,
): Selection {
  const defaultWhen = workflow ? 'always' : String(config.when ?? 'on_success')
  if (!timing.has(defaultWhen)) throw new Error('Invalid job timing')
  if (config.rules == null) {
    const legacy = (key: 'only' | 'except') => {
      const refs = list(config[key], key)
      return refs.some((ref) => {
        if (ref.includes('@')) throw new Error('Project-qualified refs are unsupported')
        if (ref === 'branches') return !!input.branch
        if (ref === 'tags') return !!input.tag
        const source = input.source.replace(/_event$/, '')
        if (ref === source || ref === source + 's' || (input.source === 'push' && ref === 'pushes'))
          return true
        if (!input.branch && !input.tag) return false
        if (ref.startsWith('/')) {
          return (
            call<{ matchedRule: number | null }>({
              op: 'rules',
              rules: [{ if: '$REF =~ $PATTERN' }],
              variables: { REF: input.branch ?? input.tag, PATTERN: ref },
              files: {},
              defaultWhen,
            }).matchedRule === 1
          )
        }
        return ref === (input.branch ?? input.tag)
      })
    }
    let reason: Decision['reason'] = 'default'
    if (config.only && !legacy('only')) reason = 'only'
    else if (config.except && legacy('except')) reason = 'except'
    else if (
      !workflow &&
      !config.only &&
      !config.except &&
      (input.mergeRequest || input.externalPullRequest)
    )
      reason = 'default-ref-filter'
    else
      return {
        decision: { reason: config.only ? 'only' : 'default' },
        when: defaultWhen,
        attributes: {},
      }
    return { decision: { reason }, when: 'never', attributes: {} }
  }
  if (config.only || config.except) throw new Error('Cannot combine rules with only/except')
  const flat = entries(config.rules, 'rules', workflow ? Infinity : 10)
  if (!flat.length) throw new Error('Expected a non-empty rules array')
  const rules = flat.map(rule)
  const result = call<{ matchedRule: number | null; when: string }>({
    op: 'rules',
    defaultWhen,
    variables: vars,
    inputs: input.inputs,
    files: { changes: input.changedFiles, byRef: input.changedFilesByRef, exists: input.existingFiles },
    rules: rules.map(({ conditions, spec }) => ({ ...conditions, when: spec.when })),
  })
  const { matchedRule, when } = result
  if (matchedRule == null) return { decision: { reason: 'no-match' }, when, attributes: {} }
  const { conditions, spec } = rules[matchedRule - 1]
  return {
    decision: { reason: when === 'never' ? 'never' : 'matched', matchedRule, conditions },
    when,
    attributes: spec,
  }
}

function allowFailure(value: unknown): Job['allowFailure'] {
  if (typeof value === 'boolean') return value
  const codes = mapping(value, 'allow_failure').exit_codes
  if (typeof codes === 'number' || (Array.isArray(codes) && codes.every(Number.isInteger)))
    return { exit_codes: codes }
  throw new Error('Expected boolean or exit_codes for allow_failure')
}

function resolveNeeds(
  call: Runtime,
  result: PipelineResult,
  groups: Map<string, string[]>,
  needs: Map<Job, unknown>,
) {
  const byName = new Map(result.jobs.map((job) => [job.name, job]))
  const nodes = new Map<string, string[]>()
  for (const job of result.jobs) {
    const raw = needs.get(job)
    if (raw === undefined) continue
    const targets = new Set<string>()
    for (const item of entries(raw, `${job.name}: needs`)) {
      const need = typeof item === 'string' ? { job: item } : mapping(item, 'needs')
      if (
        typeof need.job !== 'string' ||
        Object.keys(need).some((k) => !['job', 'optional', 'artifacts'].includes(k))
      )
        throw new Error(`${job.name}: only local job needs supported`)
      for (const name of groups.get(need.job) ?? [need.job]) {
        const target = byName.get(name)
        if (!target && need.optional === true) continue
        if (!target) throw new Error(`${job.name} needs missing job ${name}`)
        if (result.stages.indexOf(target.stage) > result.stages.indexOf(job.stage))
          throw new Error(`${job.name} needs later job ${name}`)
        targets.add(name)
      }
    }
    job.needs = [...targets]
    nodes.set(job.name, job.needs)
  }
  call({ op: 'dag', nodes: Object.fromEntries(nodes) })
}

export function render(call: Runtime, input: PipelineInput): PipelineResult {
  const result: PipelineResult = { status: 'error', jobs: [], stages: [], excluded: [], errors: [] }
  let location = 'config'
  try {
    const predefined = eventVariables(input)
    const config = mapping(call({ op: 'yaml', yaml: input.yaml }), 'config')
    if ('include' in config || 'spec' in config)
      throw new Error('Provide a merged, input-interpolated YAML document')
    const root = variables(config.variables)
    location = 'workflow'
    const workflow = select(
      call,
      input,
      mapping(config.workflow ?? {}, 'workflow'),
      { ...predefined, ...root, ...input.variables },
      true,
    )
    result.workflow = workflow.decision
    if (workflow.when === 'never') return { ...result, status: 'filtered' }
    const defaults = { ...root, ...variables(workflow.attributes.variables) }
    location = 'config'
    validateConfigLists(config, 'root')
    if (config.default != null) validateConfigLists(mapping(config.default, 'default'), 'default')
    const stages = list(entries(config.stages ?? ['build', 'test', 'deploy'], 'stages', 10), 'stages')
    const order = [...new Set(['.pre', ...stages.filter((s) => s !== '.pre' && s !== '.post'), '.post'])]
    const groups = new Map<string, string[]>()
    const needs = new Map<Job, unknown>()
    const names = new Set<string>()
    const candidates = jobs(config)
    if (!candidates.length) throw new Error('No visible jobs')
    for (const { name, config: job } of candidates) {
      location = name
      const stage = String(job.stage ?? 'test')
      if (!order.includes(stage)) throw new Error(`Unknown stage ${stage}`)
      if (!('script' in job || 'trigger' in job || 'run' in job))
        throw new Error('Missing script, trigger or run')
      validateConfigLists(job, 'job')
      const expanded = instances(name, job.parallel)
      groups.set(
        name,
        expanded.map((item) => item.name),
      )
      const setting = mapping(job.inherit ?? {}, 'inherit').variables
      const inherit =
        setting == null || typeof setting === 'boolean' ? setting : list(setting, 'inherit.variables')
      const inherited =
        inherit === false
          ? {}
          : Array.isArray(inherit)
            ? Object.fromEntries(Object.entries(defaults).filter(([k]) => inherit.includes(k)))
            : defaults
      for (const item of expanded) {
        location = item.name
        if (names.has(item.name)) throw new Error('Duplicate expanded job name')
        names.add(item.name)
        const vars = {
          ...predefined,
          ...inherited,
          ...variables(job.variables),
          ...item.vars,
          ...input.variables,
        }
        const { decision, when, attributes } = select(call, input, job, vars)
        if (when === 'never') {
          result.excluded.push({ name: item.name, decision })
          continue
        }
        const allow =
          attributes.allow_failure ?? job.allow_failure ?? (when === 'manual' && attributes.when == null)
        const startIn = attributes.start_in ?? job.start_in
        const selected: Job = {
          name: item.name,
          stage,
          when,
          decision,
          allowFailure: allowFailure(allow),
        }
        if (startIn != null) selected.startIn = String(startIn)
        result.jobs.push(selected)
        needs.set(selected, attributes.needs ?? job.needs)
      }
    }
    location = 'dependencies'
    result.stages = order.filter((s) => result.jobs.some((job) => job.stage === s))
    result.jobs.sort((a, b) => order.indexOf(a.stage) - order.indexOf(b.stage))
    resolveNeeds(call, result, groups, needs)
    result.status = result.stages.some((s) => s !== '.pre' && s !== '.post') ? 'created' : 'empty'
  } catch (error) {
    result.errors.push(`${location}: ${error instanceof Error ? error.message : String(error)}`)
    result.jobs = []
    result.stages = []
  }
  return result
}
