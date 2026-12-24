# Gitlab pipeline previewer

> ![WARNING]
> This is mostly unreviewed LLM output and copy-pasted Gitlab sources.
>
> Very much WIP, with no concrete plans for actual development.

A web-based Gitlab pipeline previewer. I really wish Gitlab had something like that for more events than just a push to default branch.

Uses snippets of Gitlab code (extracted by an LLM from Gitlab sources) and [ruby.wasm](https://github.com/ruby/ruby.wasm) to run them; so, one might hope the results would be close to what Gitlab actually does.

## Usage

Don't.

But if you really wish to, try

```bash
npm i && npm run dev
```
