<script setup lang="ts">
import { ref, onMounted, onBeforeUnmount, watch } from 'vue'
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
import { Check, Copy, FileCode2, Maximize2, Minimize2 } from '@lucide/vue'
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
  view = new EditorView({
    parent: root.value,
    doc: text.value,
    extensions: [
      yaml(),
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
onBeforeUnmount(() => view.destroy())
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
    <div class="flex-1 min-h-0 overflow-hidden" ref="root"></div>
    <footer class="editor-foot flex gap-4 items-center">
      <span>{{ text.split('\n').length }} lines</span
      ><span class="ml-auto">Ln {{ line }}, Col {{ column }}</span
      ><span>Spaces: 2</span>
    </footer>
  </section>
</template>
