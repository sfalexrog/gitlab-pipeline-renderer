import { StateEffect, StateField } from '@codemirror/state'
import { Decoration, EditorView, type DecorationSet } from '@codemirror/view'

const highlight = Decoration.mark({ class: 'yaml-match' })
const current = Decoration.mark({ class: 'yaml-current' })
const setMatches = StateEffect.define<DecorationSet>()

export const searchHighlights = StateField.define<DecorationSet>({
  create: () => Decoration.none,
  update(value, transaction) {
    for (const effect of transaction.effects) {
      if (effect.is(setMatches)) return effect.value
    }
    return transaction.docChanged ? Decoration.none : value
  },
  provide: (field) => EditorView.decorations.from(field),
})

export function showMatches(
  view: EditorView,
  matches: number[],
  length: number,
  active: number,
  scroll: boolean,
) {
  const ranges = matches.map((from, i) => (i === active ? current : highlight).range(from, from + length))
  const effects = [setMatches.of(Decoration.set(ranges))]
  const pos = matches[active]
  view.dispatch({
    effects:
      scroll && pos !== undefined
        ? [...effects, EditorView.scrollIntoView(pos, { y: 'center', x: 'nearest' })]
        : effects,
  })
}
