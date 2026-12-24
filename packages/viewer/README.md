# GitLab CI pipeline viewer

The viewer runs the [core renderer](../core/README.md) in a browser worker. YAML, case settings, and file lists stay in memory and reset when you reload the page. Job scripts are never executed.

## Run locally

From the workspace root, use Node 22.13+ and npm.

```sh
npm ci
npm run dev
```

Open the localhost link printed by Vite. The dev and production commands build core first. Restart the dev command after changing core.

## Preview a pipeline

1. Paste one merged CI document into the editor or use **Import YAML**. Resolve includes and custom tags first. The example has branch, merge request, and tag cases.
2. Pick a case or use **New case** to start from the current settings. **Edit case** changes the source, ref, MR details, variables, scalar inputs, and repository file lists. An unknown list differs from a known empty one.
3. Select a job to see its timing, needs, and rule decision. The cursor jumps to the job key in the supplied YAML. Expanded jobs share their parent definition. **Excluded** also links to omitted jobs.
4. Solid lines show explicit dependencies. Dashed lines indicate stage ordering. Jobs with explicit empty needs have no incoming lines.

## Preview changes against another ref

In **Edit case → Repository files**, enter the default diff in **Changed files**. To simulate a different diff for `changes:compare_to`, set **Changed files by ref** to a JSON object such as `{"refs/heads/main": ["src/api.ts"]}`. Keys match the ref after variable expansion. Unlisted refs use the default diff, and an empty array means no changes against that ref. No Git access is required. See the [core example](../core/README.md#changes-by-path-or-regular-expression) for `changes:regexp` syntax.

## Find definitions

Press **Ctrl+F** or **⌘F** with the editor visible, or click its magnifying glass. Search is literal and case-insensitive. **Enter** and **Shift+Enter** move between highlighted matches and wrap around. **Escape** closes the search bar.

When a preview error names a job defined in the YAML, click the underlined name to jump to its definition.

## Verify and build

```sh
npm test
npm run build
npm run preview -w packages/viewer
```

Serve the full `packages/viewer/dist` directory over HTTP, including the worker and Ruby Wasm asset. Enable compression for the large Wasm file. The viewer shares the renderer's [scope and limitations](../core/README.md#fidelity-and-scope).
