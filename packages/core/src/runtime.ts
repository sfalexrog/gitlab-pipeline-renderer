import { DefaultRubyVM } from '@ruby/wasm-wasi/dist/browser'
import ruby from 'embedded:ruby'
import { WrappedRE2 } from 'embedded:re2'

async function load() {
  const url = new URL('./ruby.wasm', import.meta.url)
  if (!BROWSER) return WebAssembly.compile(await (await import('node:fs/promises')).readFile(url))
  const response = await fetch(url)
  if (!response.ok) throw new Error(`Cannot load Ruby Wasm: ${response.status}`)
  return WebAssembly.compile(await response.arrayBuffer())
}

export async function runtime(module?: WebAssembly.Module) {
  const { vm } = await DefaultRubyVM(module ?? (await load()))
  // Retain only the last pattern, usually validated immediately before matching.
  let last: { pattern: string; re: WrappedRE2 } | undefined
  function compile(pattern: string) {
    if (last?.pattern !== pattern) {
      const re = new WrappedRE2(pattern, false, false, false)
      last?.re.delete()
      last = { pattern, re }
    }
    return last.re
  }
  const engine = vm.wrap({
    valid: (pattern: string) => compile(pattern).ok(),
    test: (pattern: string, text: string) => compile(pattern).match(text, 0, false).index >= 0,
  })
  const bridge = vm.eval(ruby).call('call', engine)
  return function call<T>(request: object): T {
    const result = JSON.parse(bridge.call('call', vm.wrap(JSON.stringify(request))).toString())
    if (result?.previewError) throw new Error(result.previewError)
    return result.value
  }
}

export type Runtime = Awaited<ReturnType<typeof runtime>>
