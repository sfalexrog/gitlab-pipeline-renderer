import { build } from 'esbuild'
import { createRequire } from 'node:module'
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises'
import { dirname, join } from 'node:path'

const resolve = createRequire(import.meta.url).resolve
const gitlab = '../../vendor/gitlab'
const ci = gitlab + '/lib/gitlab/ci'
const expr = gitlab + '/gems/gitlab-ci-config/lib/gitlab/ci/pipeline/expression'
const lexemes =
  'base value operator unary_operator logical_operator and or not equals not_equals matches not_matches boolean input null string variable parenthesis_close parenthesis_open pattern pattern/regular_expression'
const sources = [
  'src/support.rb',
  expr,
  expr + '/token',
  ...lexemes.split(' ').map((name) => expr + '/lexeme/' + name),
  expr + '/lexer',
  ...[
    'pipeline/expression/parser',
    'pipeline/expression/statement',
    'build/rules',
    'build/rules/rule',
    'build/rules/rule/clause',
    'build/rules/rule/clause/regexp_matcher',
    'build/rules/rule/clause/changes',
    'yaml_processor/dag',
  ].map((name) => ci + '/' + name),
  'src/changes.rb',
  'src/bridge.rb',
]
const ruby = (
  await Promise.all(sources.map((path) => readFile(path.endsWith('.rb') ? path : path + '.rb', 'utf8')))
).join('\n')

// Supply Emscripten with embedded bytes in both environments. Its default
// synchronous filesystem loader and Node-specific process hooks are unnecessary.
const glue = await readFile(resolve('re2-wasm/build/wasm/re2.js'), 'utf8')
const re2 = `import bytes from "re2-wasm/build/wasm/re2.wasm";
var Module = {wasmBinary: bytes};
${glue}
export const WrappedRE2 = Module.WrappedRE2;`
const embedded = {
  name: 'embedded',
  setup(b) {
    b.onResolve({ filter: /^embedded:/ }, ({ path }) => ({ path, namespace: 'embedded' }))
    b.onLoad({ filter: /.*/, namespace: 'embedded' }, ({ path }) => ({
      contents: path === 'embedded:ruby' ? ruby : re2,
      loader: path === 'embedded:ruby' ? 'text' : 'js',
      resolveDir: process.cwd(),
    }))
  },
}
await mkdir('dist/licenses', { recursive: true })
const runtime = resolve('@ruby/3.4-wasm-wasi/dist/ruby+stdlib.wasm')
await copyFile(runtime, 'dist/ruby.wasm')
for (const browser of [false, true]) {
  await build({
    entryPoints: ['src/index.ts'],
    bundle: true,
    format: 'esm',
    platform: 'browser',
    target: 'es2022',
    outfile: browser ? 'dist/browser.js' : 'dist/index.js',
    plugins: [embedded],
    loader: { '.wasm': 'binary' },
    define: { BROWSER: String(browser), process: 'undefined' },
    external: ['node:fs/promises', 'fs', 'path'],
  })
}
const shim = dirname(
  resolve('@bjorn3/browser_wasi_shim', { paths: [dirname(resolve('@ruby/wasm-wasi'))] }),
)
for (const [name, path] of Object.entries({
  gitlab: gitlab + '/LICENSE',
  ruby: join(dirname(runtime), 'LICENSE'),
  'ruby-NOTICE': join(dirname(runtime), 'NOTICE'),
  re2: resolve('re2-wasm/LICENSE'),
  wasi: join(shim, '../LICENSE-MIT'),
}))
  await copyFile(path, 'dist/licenses/' + name)
await writeFile(
  'dist/licenses/source.txt',
  'https://gitlab.com/gitlab-org/gitlab/-/tree/' + (await readFile(gitlab + '/REVISION', 'utf8')),
)
