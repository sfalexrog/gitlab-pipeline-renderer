<script setup lang="ts">
import { computed, ref, onBeforeUnmount, watch, nextTick, shallowRef } from 'vue'
import { TabsRoot, TabsList, TabsTrigger } from 'reka-ui'
import {
  GitBranch,
  GitMerge,
  Tag,
  Plus,
  Pencil,
  Upload,
  Workflow,
  ArrowUpRight,
  RotateCcw,
  SlidersHorizontal,
  EyeOff,
  ChevronDown,
  ChevronUp,
  Maximize2,
  Minimize2,
  LoaderCircle,
  AlertCircle,
  ArrowRight,
  MousePointer2,
} from '@lucide/vue'
import type { PipelineResult, PipelineSource, Decision } from '@gitlab-ci-yaml-merger/core'
import YamlEditor from './YamlEditor.vue'
import CaseDialog from './CaseDialog.vue'
import PipelineGraph from './PipelineGraph.vue'
import { definitions, jobPosition, errorParts, examples, type Scenario } from './model'
import sample from './example.yml?raw'

const text = ref(sample),
  filename = ref('.gitlab-ci.yml')
const editor = ref<InstanceType<typeof YamlEditor>>(),
  file = ref<HTMLInputElement>()
const cases = ref<Scenario[]>([...examples]),
  active = ref('branch')
const current = computed(() => cases.value.find((c) => c.id === active.value)!)
const options = computed(() => current.value.options)
const variableCount = computed(() => Object.keys(options.value.variables ?? {}).length)
const request = computed(() => options.value.mergeRequest ?? options.value.externalPullRequest)
const draft = ref<Scenario>(),
  isNew = ref(false)
let nextCase = 0
function edit(create = false) {
  isNew.value = create
  draft.value = create ? { id: 'case-' + ++nextCase, name: '', options: { ...options.value } } : current.value
}
function save(item: Scenario) {
  if (isNew.value) cases.value.push(item)
  else cases.value = cases.value.map((c) => (c.id === item.id ? item : c))
  active.value = item.id
  draft.value = undefined
  nextTick(() =>
    document
      .querySelector('.tab[data-state=active]')
      ?.scrollIntoView({ block: 'nearest', inline: 'nearest' }),
  )
}
function remove() {
  cases.value = cases.value.filter((c) => c.id !== active.value)
  active.value = cases.value[0].id
  draft.value = undefined
}
const sources = ref<PipelineSource[]>([])
const result = shallowRef<PipelineResult>()
const selected = ref('unit-tests'),
  excluded = ref(false),
  busy = ref(true),
  error = ref('')
const expanded = ref<'editor' | 'pipeline' | null>(null)
const index = computed(() => definitions(text.value))
const position = computed(() => jobPosition(index.value, selected.value))
const line = computed(() =>
  position.value === undefined ? undefined : text.value.slice(0, position.value).split('\n').length,
)
const job = computed(() => result.value?.jobs.find((j) => j.name === selected.value))
const decision = computed(
  () => job.value?.decision ?? result.value?.excluded.find((j) => j.name === selected.value)?.decision,
)
const message = computed(() => error.value || result.value?.errors.join('\n'))
const diagnostic = computed(() => errorParts(message.value ?? '', index.value))
function explanation(d: Decision) {
  switch (d.reason) {
    case 'matched':
      return 'Matched rule #' + d.matchedRule
    case 'never':
      return 'Rule #' + d.matchedRule + ' · when: never'
    case 'no-match':
      return 'No matching rule'
    case 'default-ref-filter':
      return 'Default ref filter'
    case 'only':
    case 'except':
      return d.reason + ' filter'
    default:
      return 'Included by default'
  }
}
function conditions(d: Decision) {
  const c = d.conditions
  const changes = c?.changes
  const paths = Array.isArray(changes) ? changes : changes && 'paths' in changes ? changes.paths : undefined
  return [
    c?.if,
    paths && 'changes: ' + paths.join(', '),
    changes && 'regexp' in changes && 'changes:regexp: ' + changes.regexp,
    changes && 'compare_to' in changes && 'compare_to: ' + changes.compare_to,
    c?.exists && 'exists: ' + c.exists.join(', '),
  ]
    .filter(Boolean)
    .join(' · ')
}
async function select(name: string, focus = true) {
  excluded.value = false
  selected.value = name
  if (focus && expanded.value === 'pipeline') expanded.value = null
  await nextTick()
  if (position.value !== undefined) editor.value?.jump(position.value, focus)
}
let id = 0
const worker = new Worker(new URL('./renderer.worker.ts', import.meta.url), { type: 'module' })
worker.onmessage = ({ data }) => {
  if (data.sources) {
    sources.value = data.sources
    return
  }
  if (data.id !== id) return
  busy.value = false
  error.value = data.error ?? ''
  result.value = data.result
  const jobs = result.value?.jobs ?? []
  if (!jobs.some((j) => j.name === selected.value)) selected.value = jobs[0]?.name ?? ''
  if (selected.value && !expanded.value && !document.activeElement?.closest('.cm-editor, .yaml-search'))
    select(selected.value, false)
}
worker.onerror = () => {
  busy.value = false
  error.value = 'Could not load the pipeline worker. Reload the page to retry.'
}
watch(
  [text, current],
  (_, __, cleanup) => {
    const requestId = ++id
    busy.value = true
    excluded.value = false
    error.value = ''
    const timer = setTimeout(
      () =>
        worker.postMessage({
          id: requestId,
          input: JSON.parse(JSON.stringify({ ...options.value, yaml: text.value })),
        }),
      requestId === 1 ? 0 : 270,
    )
    cleanup(() => clearTimeout(timer))
  },
  { immediate: true },
)
onBeforeUnmount(() => worker.terminate())
async function upload() {
  const selectedFile = file.value?.files?.[0]
  if (!selectedFile) return
  try {
    text.value = await selectedFile.text()
    filename.value = selectedFile.name
  } catch {
    error.value = 'Could not read this file.'
  }
  file.value!.value = ''
}
function reset() {
  if (text.value !== sample && !confirm('Replace the current YAML with the example?')) return
  text.value = sample
  filename.value = '.gitlab-ci.yml'
}
</script>
<template>
  <div class="workspace" @keydown.esc="expanded = null">
    <header class="topbar flex items-center gap-3">
      <div class="logo"><Workflow /></div>
      <h1>Pipeline Viewer</h1>
      <span class="brand-sub hidden sm:block">GitLab CI</span>
      <div class="ml-auto flex items-center gap-3">
        <span class="local hidden md:flex"><i />Local preview</span>
        <button class="btn quiet hidden sm:flex" @click="reset"><RotateCcw />Load example</button>
        <button class="btn primary" @click="file?.click()"><Upload />Import YAML</button>
        <input ref="file" type="file" accept=".yaml,.yml,text/yaml" hidden @change="upload" />
      </div>
    </header>
    <main :class="{ expanded }">
      <YamlEditor
        v-show="expanded !== 'pipeline'"
        ref="editor"
        v-model="text"
        :filename="filename"
        :expanded="expanded === 'editor'"
        @expand="expanded = expanded ? null : 'editor'"
      />
      <div v-show="expanded !== 'editor'" class="right-pane flex flex-col min-w-0 min-h-0">
        <section class="panel cases">
          <header class="panel-head">
            <SlidersHorizontal class="accent" />
            <h2>Pipeline cases</h2>
            <button class="ml-auto btn subtle" @click="edit(true)"><Plus />New case</button>
          </header>
          <TabsRoot v-model="active">
            <TabsList aria-label="Pipeline cases" class="tabs">
              <TabsTrigger v-for="item in cases" :key="item.id" :value="item.id" class="tab">
                <Tag v-if="item.options.tag" /><GitBranch v-else-if="item.options.branch" /><GitMerge
                  v-else
                />{{ item.name }}
              </TabsTrigger>
            </TabsList>
          </TabsRoot>
          <div class="summary">
            <div class="flex flex-wrap items-center gap-x-5 gap-y-2 min-w-0">
              <span
                >Source <code>{{ options.source }}</code></span
              >
              <span v-if="request"
                ><code>{{ request.sourceBranch }}</code> <ArrowRight />
                <code>{{ request.targetBranch }}</code></span
              >
              <span v-else
                >{{ options.tag ? 'Tag' : 'Branch' }} <code>{{ options.tag ?? options.branch }}</code></span
              >
              <span v-if="variableCount"
                >{{ variableCount }} {{ variableCount === 1 ? 'variable' : 'variables' }}</span
              >
            </div>
            <button class="btn quiet ml-auto shrink-0" @click="edit()"><Pencil />Edit case</button>
          </div>
        </section>
        <section class="panel pipeline flex flex-1 min-h-0 flex-col" aria-label="Pipeline preview">
          <header class="panel-head">
            <Workflow class="accent" />
            <h2>Pipeline</h2>
            <LoaderCircle v-if="busy" class="animate-spin accent" />
            <span class="totals" v-else-if="result"
              >{{ result.stages.length }} {{ result.stages.length === 1 ? 'stage' : 'stages' }} <b>·</b>
              {{ result.jobs.length }} {{ result.jobs.length === 1 ? 'job' : 'jobs' }}</span
            >
            <button
              class="btn quiet ml-auto"
              v-if="result?.excluded.length"
              @click="excluded = !excluded"
              :aria-expanded="excluded"
            >
              <EyeOff />{{ result.excluded.length }} excluded <ChevronUp v-if="excluded" /><ChevronDown
                v-else
              />
            </button>
            <button
              class="icon"
              :class="{ 'ml-auto': !result?.excluded.length }"
              :title="expanded ? 'Restore workspace' : 'Expand pipeline'"
              aria-label="Toggle pipeline size"
              @click="expanded = expanded ? null : 'pipeline'"
            >
              <Minimize2 v-if="expanded" /><Maximize2 v-else />
            </button>
          </header>
          <div v-if="excluded" class="excluded">
            <button
              v-for="item in result?.excluded"
              :key="item.name"
              @click="select(item.name)"
            >
              <span>{{ item.name }}</span
              >{{ explanation(item.decision) }} <ArrowUpRight />
            </button>
          </div>
          <div v-if="message" class="placeholder" role="alert">
            <AlertCircle class="text-red-600" /><strong>Preview unavailable</strong>
            <div class="diagnostic">
              <template v-for="(part, i) in diagnostic" :key="i">
                <button
                  v-if="part.job"
                  class="error-job"
                  :title="'Go to ' + part.job"
                  @click="select(part.job)"
                >{{ part.text }}</button>
                <template v-else>{{ part.text }}</template>
              </template>
            </div>
          </div>
          <PipelineGraph
            v-else-if="result?.status === 'created'"
            :result="result"
            :selected="selected"
            @select="select"
          />
          <div v-else class="placeholder" role="status">
            <LoaderCircle class="animate-spin" v-if="busy" /><Workflow v-else />
            <strong>{{
              busy
                ? 'Preparing preview…'
                : result?.status === 'filtered'
                  ? 'Filtered by workflow rules'
                  : 'No jobs for this case'
            }}</strong>
            <span v-if="result?.status === 'filtered' && result.workflow"
              >{{ explanation(result.workflow) }} {{ conditions(result.workflow) }}</span
            >
          </div>
          <div class="inspect" v-if="decision && !message">
            <div class="flex items-center gap-2">
              <span class="job-mark" :class="{ off: !job }"></span>
              <h2 class="truncate">{{ selected }}</h2>
              <span class="badge">{{ job?.stage ?? 'excluded' }}</span>
              <button v-if="line" class="btn link ml-auto" @click="select(selected)">
                Line {{ line }}<ArrowUpRight />
              </button>
            </div>
            <div class="props" v-if="job">
              <span
                >When <code>{{ job.when }}</code></span
              >
              <span v-if="job.startIn"
                >Start in <code>{{ job.startIn }}</code></span
              ><span
                >Allow failure
                <code>{{
                  typeof job.allowFailure === 'boolean' ? job.allowFailure : JSON.stringify(job.allowFailure)
                }}</code></span
              >
              <span
                >Needs <code>{{ job.needs?.join(', ') || (job.needs ? 'None' : 'Stage order') }}</code></span
              >
            </div>
            <div class="reason">
              <span>{{ explanation(decision) }}</span
              ><code v-if="conditions(decision)">{{ conditions(decision) }}</code>
            </div>
          </div>
          <div class="hint" v-else-if="result?.status === 'created'">
            <MousePointer2 /> Select a job to locate it in the YAML.
          </div>
        </section>
      </div>
    </main>
    <CaseDialog
      v-if="draft"
      :initial="draft"
      :sources="sources"
      :is-new="isNew"
      :can-delete="cases.length > 1"
      @close="draft = undefined"
      @save="save"
      @remove="remove"
    />
  </div>
</template>
