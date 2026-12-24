<script setup lang="ts">
import { computed, ref, onMounted, onBeforeUnmount, watch, nextTick } from 'vue'
import type { Job, PipelineResult } from '@gitlab-ci-yaml-merger/core'
import { Box, FlaskConical, Rocket, Layers, Play, Clock3, CircleDot, GitBranch } from '@lucide/vue'
const props = defineProps<{ result: PipelineResult; selected: string }>()
defineEmits<{ select: [name: string] }>()
const canvas = ref<HTMLDivElement>()
const stages = computed(() =>
  props.result.stages.map((name) => ({ name, jobs: props.result.jobs.filter((j) => j.stage === name) })),
)
function icon(name: string) {
  if (/build|compile|package/i.test(name)) return Box
  if (/test|check|lint/i.test(name)) return FlaskConical
  if (/deploy|release|publish/i.test(name)) return Rocket
  return Layers
}
const ports = ref<{ from: string; to: string; d: string; implicit: boolean }[]>([])
function measure() {
  const parent = canvas.value
  if (!parent) return
  const origin = parent.getBoundingClientRect()
  const boxes = new Map(
    Array.from(parent.querySelectorAll<HTMLElement>('[data-job]'), (el) => [
      el.dataset.job!,
      el.getBoundingClientRect(),
    ]),
  )
  const edges: typeof ports.value = []
  function connect(from: string, to: Job) {
    const a = boxes.get(from),
      b = boxes.get(to.name)
    if (!a || !b) return
    const x = a.right - origin.left,
      y = a.top + a.height / 2 - origin.top
    const u = b.left - origin.left,
      v = b.top + b.height / 2 - origin.top
    let d: string
    if (u < x) d = `M${x} ${y} C${x + 25} ${y} ${x + 25} ${v} ${x} ${v}`
    else if (u - x > a.width) {
      // Route skipped stages above their jobs.
      d = `M${x} ${y} C${x + 25} ${y} ${x + 10} 48 ${x + 38} 48 H${u - 38} C${u - 10} 48 ${u - 25} ${v} ${u} ${v}`
    } else d = `M${x} ${y} C${(x + u) / 2} ${y} ${(x + u) / 2} ${v} ${u} ${v}`
    edges.push({ from, to: to.name, d, implicit: false })
  }
  stages.value.forEach((stage, i) => {
    for (const job of stage.jobs) job.needs?.forEach((name) => connect(name, job))
    if (!i) return
    // A shared rail represents the previous stage barrier. This keeps the
    // number of paths linear even for two full matrices of parallel jobs.
    const waiting = stage.jobs.filter((job) => !job.needs)
    if (!waiting.length) return
    const previous = stages.value[i - 1].jobs
    const mid = (boxes.get(previous[0].name)!.right + boxes.get(waiting[0].name)!.left) / 2 - origin.left
    const ys: number[] = []
    for (const job of [...previous, ...waiting]) {
      const box = boxes.get(job.name)!
      const incoming = box.left - origin.left > mid
      const x = (incoming ? box.left : box.right) - origin.left
      const y = box.top + box.height / 2 - origin.top
      ys.push(y)
      edges.push({ from: job.name, to: '', d: `M${x} ${y} H${mid}`, implicit: true })
    }
    edges.push({ from: '', to: '', d: `M${mid} ${Math.min(...ys)} V${Math.max(...ys)}`, implicit: true })
  })
  ports.value = edges
}
const observer = new ResizeObserver(measure)
onMounted(() => {
  observer.observe(canvas.value!)
  measure()
})
onBeforeUnmount(() => observer.disconnect())
watch(
  () => props.result,
  async () => {
    await nextTick()
    measure()
  },
)
</script>
<template>
  <div class="graph-scroll">
    <div
      ref="canvas"
      class="canvas"
      :style="{ '--count': stages.length, '--rows': Math.max(...stages.map((s) => s.jobs.length)) }"
    >
      <svg class="edges" aria-hidden="true">
        <path
          v-for="(edge, index) of ports"
          :key="index"
          :d="edge.d"
          :class="{ current: selected === edge.from || selected === edge.to, implicit: edge.implicit }"
        />
      </svg>
      <div class="stage" v-for="stage in stages" :key="stage.name">
        <h3>
          <component :is="icon(stage.name)" /><span class="truncate" :title="stage.name">{{
            stage.name
          }}</span
          ><small>{{ stage.jobs.length }}</small>
        </h3>
        <div class="stack">
          <button
            v-for="job in stage.jobs"
            :key="job.name"
            class="node"
            :data-job="job.name"
            :aria-pressed="selected === job.name"
            :title="job.name + ' · ' + job.when"
            @click="$emit('select', job.name)"
          >
            <span class="job-icon" :class="{ manual: job.when === 'manual' }">
              <Play v-if="job.when === 'manual'" fill="currentColor" /><Clock3
                v-else-if="job.when === 'delayed'"
              /><GitBranch v-else-if="job.when === 'on_failure'" /><CircleDot v-else />
            </span>
            <span class="truncate">{{ job.name }}</span>
          </button>
        </div>
      </div>
    </div>
  </div>
</template>
