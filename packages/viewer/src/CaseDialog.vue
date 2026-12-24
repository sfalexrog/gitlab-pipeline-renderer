<script setup lang="ts">
import { ref, computed } from 'vue'
import {
  DialogRoot,
  DialogPortal,
  DialogOverlay,
  DialogContent,
  DialogTitle,
  DialogDescription,
  DialogClose,
} from 'reka-ui'
import { Trash2, X } from '@lucide/vue'
import type { PipelineSource, PipelineEvent } from '@gitlab-ci-yaml-merger/core'
import type { Scenario } from './model'
const props = defineProps<{
  initial: Scenario
  isNew: boolean
  sources: PipelineSource[]
  canDelete: boolean
}>()
const emit = defineEmits<{ close: []; save: [item: Scenario]; remove: [] }>()
const initial = props.initial.options
const name = ref(props.initial.name),
  source = ref(initial.source)
const kind = ref(initial.tag ? 'tag' : 'branch')
const request = initial.mergeRequest ?? initial.externalPullRequest
const branch = ref(initial.branch ?? request?.sourceBranch ?? 'main'),
  tag = ref(initial.tag ?? 'v1.0.0')
const target = ref(request?.targetBranch ?? initial.defaultBranch ?? 'main'),
  iid = ref(request?.iid)
const eventType = ref(initial.mergeRequest?.eventType ?? 'detached')
const defaultBranch = ref(initial.defaultBranch ?? '')
const isMR = computed(
  () => source.value === 'merge_request_event' || source.value === 'external_pull_request_event',
)
const variables = ref(JSON.stringify(initial.variables ?? {}, null, 2))
const inputs = ref(JSON.stringify(initial.inputs ?? {}, null, 2))
const byRef = ref(JSON.stringify(initial.changedFilesByRef ?? {}, null, 2))
const changed = ref(initial.changedFiles?.join('\n') ?? ''),
  existing = ref(initial.existingFiles?.join('\n') ?? '')
const changedKnown = ref(initial.changedFiles !== undefined),
  existingKnown = ref(initial.existingFiles !== undefined)
const error = ref(''),
  confirmDelete = ref(false)
function event(): PipelineEvent {
  const data = {
    sourceBranch: branch.value.trim(),
    targetBranch: target.value.trim(),
    iid: iid.value || undefined,
  }
  if (source.value === 'merge_request_event')
    return { source: source.value, mergeRequest: { ...data, eventType: eventType.value } }
  if (source.value === 'external_pull_request_event')
    return { source: source.value, externalPullRequest: data }
  return kind.value === 'branch'
    ? { source: source.value, branch: branch.value.trim() }
    : { source: source.value, tag: tag.value.trim() }
}
function dictionary(text: string, label: 'Variables' | 'Inputs' | 'Changed files by ref') {
  let value
  try {
    value = JSON.parse(text.trim() || '{}')
  } catch {
    throw Error(label + ' must be valid JSON.')
  }
  if (!value || Array.isArray(value) || typeof value !== 'object')
    throw Error(label + ' must be a JSON object.')
  for (const v of Object.values(value)) {
    if (label === 'Changed files by ref') {
      if (!Array.isArray(v) || v.some((path) => typeof path !== 'string'))
        throw Error('Each comparison ref needs an array of file paths.')
      continue
    }
    if (typeof v !== 'string' && (label === 'Variables' || !['number', 'boolean'].includes(typeof v)))
      throw Error(label + ' has an invalid value.')
  }
  return value
}
const paths = (raw: string, known: boolean) =>
  raw.trim() || known
    ? raw
        .split('\n')
        .map((p) => p.trim())
        .filter(Boolean)
    : undefined
function save() {
  try {
    if (
      !name.value.trim() ||
      !(isMR.value
        ? branch.value.trim() && target.value.trim()
        : kind.value === 'tag'
          ? tag.value.trim()
          : branch.value.trim())
    )
      throw Error('Fill in the case name and ref fields.')
    emit('save', {
      id: props.initial.id,
      name: name.value.trim(),
      options: {
        ...event(),
        defaultBranch: defaultBranch.value.trim() || undefined,
        variables: dictionary(variables.value, 'Variables'),
        inputs: dictionary(inputs.value, 'Inputs'),
        changedFiles: paths(changed.value, changedKnown.value),
        changedFilesByRef: dictionary(byRef.value, 'Changed files by ref'),
        existingFiles: paths(existing.value, existingKnown.value),
      },
    })
  } catch (e) {
    error.value = String(e)
  }
}
</script>
<template>
  <DialogRoot :open="true" @update:open="!$event && emit('close')"
    ><DialogPortal>
      <DialogOverlay class="scrim" />
      <DialogContent class="modal">
        <div class="flex items-center justify-between">
          <DialogTitle class="text-lg font-semibold">{{
            isNew ? 'New pipeline case' : 'Edit pipeline case'
          }}</DialogTitle>
          <DialogClose class="icon" aria-label="Close"><X /></DialogClose>
        </div>
        <DialogDescription class="muted mt-1 mb-5"
          >Set the event and repository context for this preview.</DialogDescription
        >
        <form @submit.prevent="save">
          <div class="form-grid">
            <label
              >Case name<input v-model="name" required maxlength="60" placeholder="Release branch"
            /></label>
            <label
              >Pipeline source<select v-model="source">
                <option v-for="s in sources" :key="s">{{ s }}</option>
              </select></label
            >
            <template v-if="isMR">
              <label>Source branch<input v-model="branch" required /></label>
              <label>Target branch<input v-model="target" required /></label>
              <label
                >Request IID<input type="number" min="1" v-model.number="iid" placeholder="Optional"
              /></label>
              <label v-if="source === 'merge_request_event'"
                >Event type<select v-model="eventType">
                  <option>detached</option>
                  <option>merged_result</option>
                  <option>merge_train</option>
                </select></label
              >
            </template>
            <template v-else>
              <label
                >Ref type<select v-model="kind">
                  <option value="branch">Branch</option>
                  <option value="tag">Tag</option>
                </select></label
              >
              <label v-if="kind === 'branch'">Branch<input v-model="branch" required /></label>
              <label v-else>Tag<input v-model="tag" required /></label>
            </template>
            <label>Default branch<input v-model="defaultBranch" placeholder="Optional" /></label>
          </div>
          <details>
            <summary>Variables and inputs</summary>
            <div class="form-grid">
              <label
                >Variables · JSON<textarea v-model="variables" spellcheck="false" /><small
                  >Use string values.</small
                ></label
              >
              <label
                >Inputs · JSON<textarea v-model="inputs" spellcheck="false" /><small
                  >Strings, numbers or booleans.</small
                ></label
              >
            </div>
          </details>
          <details>
            <summary>Repository files</summary>
            <p class="muted mb-3">Enter one relative path per line. Leave blank for unknown.</p>
            <div class="form-grid">
              <div>
                <label>Changed files<textarea v-model="changed" placeholder="src/main.ts" /></label>
                <label v-if="!changed.trim()" class="check"
                  ><input type="checkbox" v-model="changedKnown" />No changed files</label
                >
              </div>
              <div>
                <label>Existing files<textarea v-model="existing" placeholder="package.json" /></label>
                <label v-if="!existing.trim()" class="check"
                  ><input type="checkbox" v-model="existingKnown" />No existing files</label
                >
              </div>
            </div>
            <label class="mb-4"
              >Changed files by ref · JSON
              <textarea v-model="byRef" spellcheck="false" />
              <small
                >Optional compare_to overrides, e.g. {"refs/heads/main": ["src/main.ts"]}. Other refs use
                Changed files.</small
              >
            </label>
          </details>
          <p role="alert" class="text-red-700" v-if="error">{{ error }}</p>
          <div class="flex flex-wrap gap-2 mt-5">
            <button
              type="button"
              v-if="!isNew && canDelete"
              class="btn danger"
              @click="confirmDelete ? emit('remove') : (confirmDelete = true)"
            >
              <Trash2 />{{ confirmDelete ? 'Confirm delete' : 'Delete' }}
            </button>
            <DialogClose class="btn ml-auto" type="button">Cancel</DialogClose>
            <button class="btn primary">{{ isNew ? 'Create case' : 'Save changes' }}</button>
          </div>
        </form>
      </DialogContent>
    </DialogPortal></DialogRoot
  >
</template>
