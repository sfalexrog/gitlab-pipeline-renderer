<script setup lang="ts">
import { ref, computed, nextTick, onMounted, onBeforeUnmount, watch } from 'vue'
import {
  EditorView,
  keymap,
  lineNumbers,
  highlightActiveLine,
  highlightActiveLineGutter,
} from '@codemirror/view'
import { EditorState } from '@codemirror/state'
import { history, historyKeymap, defaultKeymap, indentWithTab } from '@codemirror/commands'
import { syntaxHighlighting, HighlightStyle } from '@codemirror/language'
import { yaml } from '@codemirror/lang-yaml'
import { tags } from '@lezer/highlight'
import { findMatches } from './model'
import { searchHighlights, showMatches } from './search'
import { Check, Copy, FileCode2, Maximize2, Minimize2, Search, ChevronUp, ChevronDown, X } from '@lucide/vue'
const text = defineModel<string>({ required: true })
defineProps<{ expanded: boolean; filename: string }>()
defineEmits<{ expand: [] }>()
const root = ref<HTMLDivElement>()
const line = ref(1),
  column = ref(1),
  copied = ref(false)
let view: EditorView
const highlight = HighlightStyle.define([
  { tag: [tags.propertyName, tags.definition(tags.propertyName)], color: '#6341bc', fontWeight: '550' },
  { tag: [tags.string, tags.literal], color: '#126655' },
  { tag: tags.comment, color: '#8992a4', fontStyle: 'italic' },
  { tag: [tags.bool, tags.number], color: '#b84c13' },
  { tag: tags.punctuation, color: '#657289' },
])
onMounted(() => {
  window.addEventListener('keydown', shortcut)
  view = new EditorView({
    parent: root.value,
    doc: text.value,
    extensions: [
      yaml(),
      searchHighlights,
      lineNumbers(),
      history(),
      keymap.of([indentWithTab, ...defaultKeymap, ...historyKeymap]),
      highlightActiveLine(),
      highlightActiveLineGutter(),
      syntaxHighlighting(highlight),
      EditorState.tabSize.of(2),
      EditorView.contentAttributes.of({ 'aria-label': 'Merged YAML', spellcheck: 'false' }),
      EditorView.updateListener.of((update) => {
        if (update.docChanged) text.value = update.state.doc.toString()
        const pos = update.state.selection.main.head
        const active = update.state.doc.lineAt(pos)
        line.value = active.number
        column.value = pos - active.from + 1
      }),
    ],
  })
})
watch(text, (value) => {
  if (value !== view.state.doc.toString())
    view.dispatch({
      changes: { from: 0, to: view.state.doc.length, insert: value },
      selection: { anchor: 0 },
    })
})
onBeforeUnmount(() => {
  window.removeEventListener('keydown', shortcut)
  view.destroy()
})

const searching = ref(false)
const searchInput = ref<HTMLInputElement>()
const query = ref('')
const matches = computed(() => (searching.value ? findMatches(text.value, query.value) : []))
const current = ref(0)

function shortcut(event: KeyboardEvent) {
  if (!(event.ctrlKey || event.metaKey) || event.key.toLowerCase() !== 'f' || event.altKey || event.shiftKey)
    return
  if (
    event.defaultPrevented ||
    !root.value?.getClientRects().length ||
    document.querySelector('[role="dialog"]')
  )
    return
  event.preventDefault()
  openSearch()
}
async function openSearch() {
  const selection = view.state.selection.main
  if (view.hasFocus && !selection.empty) {
    const selected = view.state.sliceDoc(selection.from, selection.to)
    if (!selected.includes('\n')) query.value = selected
  }
  searching.value = true
  await nextTick()
  searchInput.value?.focus()
  searchInput.value?.select()
}
function closeSearch() {
  searching.value = false
  view.focus()
}
function navigate(delta: number) {
  const count = matches.value.length
  if (!count) return
  current.value = (current.value + delta + count) % count
  showMatches(view, matches.value, query.value.length, current.value, true)
}
watch(
  matches,
  (hits) => {
    // Editing YAML must not pull the viewport away from the typing cursor.
    const scroll = searching.value && !view.hasFocus
    const start = hits.findIndex((pos) => pos >= view.state.selection.main.from)
    current.value = start < 0 ? 0 : start
    showMatches(view, hits, query.value.length, current.value, scroll)
  },
  { flush: 'post' },
)
function jump(pos: number, focus = true) {
  view.dispatch({
    selection: { anchor: pos },
    effects: EditorView.scrollIntoView(pos, { y: 'nearest', yMargin: 65 }),
  })
  if (focus) {
    view.focus()
    view.dom.scrollIntoView({ block: 'nearest' })
  }
}
defineExpose({ jump })
async function copy() {
  try {
    await navigator.clipboard.writeText(text.value)
    copied.value = true
    setTimeout(() => (copied.value = false), 1400)
  } catch {
    view.focus()
    view.dispatch({ selection: { anchor: 0, head: view.state.doc.length } })
  }
}
</script>
<template>
  <section class="panel flex flex-col min-h-0" aria-label="YAML editor">
    <header class="panel-head">
      <FileCode2 class="accent" />
      <h2 class="truncate">{{ filename }}</h2>
      <span class="badge">YAML</span>
      <div class="ml-auto flex gap-1">
        <button
          class="icon"
          title="Find in YAML (Ctrl/⌘ F)"
          aria-label="Find in YAML"
          :aria-expanded="searching"
          @click="openSearch"
        >
          <Search />
        </button>
        <button class="icon" title="Copy YAML" aria-label="Copy YAML" @click="copy">
          <Check v-if="copied" /><Copy v-else />
        </button>
        <button
          class="icon"
          :aria-label="expanded ? 'Restore workspace' : 'Expand editor'"
          :title="expanded ? 'Restore workspace' : 'Expand editor'"
          @click="$emit('expand')"
        >
          <Minimize2 v-if="expanded" /><Maximize2 v-else />
        </button>
      </div>
    </header>
    <div v-if="searching" class="yaml-search" role="search" @keydown.esc.stop.prevent="closeSearch">
      <input
        ref="searchInput"
        v-model="query"
        aria-label="Search YAML"
        placeholder="Find in YAML"
        spellcheck="false"
        @keydown.enter.prevent="navigate($event.shiftKey ? -1 : 1)"
      />
      <span aria-live="polite">{{
        matches.length ? current + 1 + ' / ' + matches.length : query ? 'No matches' : ''
      }}</span>
      <button
        class="icon"
        title="Previous match (Shift+Enter)"
        aria-label="Previous match"
        :disabled="!matches.length"
        @click="navigate(-1)"
      >
        <ChevronUp />
      </button>
      <button
        class="icon"
        title="Next match (Enter)"
        aria-label="Next match"
        :disabled="!matches.length"
        @click="navigate(1)"
      >
        <ChevronDown />
      </button>
      <button class="icon" title="Close search (Esc)" aria-label="Close search" @click="closeSearch">
        <X />
      </button>
    </div>
    <div class="flex-1 min-h-0 overflow-hidden" ref="root"></div>
    <footer class="editor-foot flex gap-4 items-center">
      <span>{{ text.split('\n').length }} lines</span
      ><span class="ml-auto">Ln {{ line }}, Col {{ column }}</span
      ><span>Spaces: 2</span>
    </footer>
  </section>
</template>
