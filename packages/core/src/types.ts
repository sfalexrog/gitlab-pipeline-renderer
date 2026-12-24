// Enums::Ci::Pipeline.sources, excluding the null "unknown" sentinel.
export const pipelineSources = [
  'push',
  'web',
  'trigger',
  'schedule',
  'api',
  'external',
  'pipeline',
  'chat',
  'webide',
  'merge_request_event',
  'external_pull_request_event',
  'parent_pipeline',
  'ondemand_dast_scan',
  'ondemand_dast_validation',
  'security_orchestration_policy',
  'container_registry_push',
  'duo_workflow',
  'pipeline_execution_policy_schedule',
  'dependency_management_security_update',
] as const
export type PipelineSource = (typeof pipelineSources)[number]

type RefSource = Exclude<PipelineSource, 'merge_request_event' | 'external_pull_request_event'>
type RequestRef = { sourceBranch: string; targetBranch: string; iid?: number }
export type PipelineEvent =
  | { source: RefSource; branch: string; tag?: never; mergeRequest?: never; externalPullRequest?: never }
  | { source: RefSource; tag: string; branch?: never; mergeRequest?: never; externalPullRequest?: never }
  | {
      source: 'merge_request_event'
      mergeRequest: RequestRef & {
        eventType?: 'detached' | 'merged_result' | 'merge_train'
      }
      branch?: never
      tag?: never
      externalPullRequest?: never
    }
  | {
      source: 'external_pull_request_event'
      externalPullRequest: RequestRef
      branch?: never
      tag?: never
      mergeRequest?: never
    }

export type PipelineInput = PipelineEvent & {
  /** Single, include-resolved GitLab CI document. */
  yaml: string
  defaultBranch?: string
  variables?: Record<string, string>
  inputs?: Record<string, string | number | boolean>
  changedFiles?: string[]
  /** Optional diffs keyed by the exact expanded changes:compare_to ref. */
  changedFilesByRef?: Record<string, string[]>
  existingFiles?: string[]
}

export type ChangesCondition =
  | string[]
  | { paths: string[]; compare_to: string }
  | { regexp: string; compare_to?: string }

export interface Decision {
  reason: 'default' | 'default-ref-filter' | 'matched' | 'no-match' | 'never' | 'only' | 'except'
  /** One-based position in the expanded rules list. */
  matchedRule?: number
  conditions?: { if?: string; changes?: ChangesCondition; exists?: string[] }
}
export interface Job {
  name: string
  stage: string
  when: string
  allowFailure: boolean | { exit_codes: number | number[] }
  startIn?: string
  /** Omitted for stage ordering, [] for immediately eligible jobs. */
  needs?: string[]
  decision: Decision
}
export interface PipelineResult {
  status: 'created' | 'filtered' | 'empty' | 'error'
  workflow?: Decision
  stages: string[]
  jobs: Job[]
  excluded: { name: string; decision: Decision }[]
  errors: string[]
}
