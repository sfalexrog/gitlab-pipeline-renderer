declare module 'embedded:ruby' {
  const source: string
  export default source
}
declare module 'embedded:re2' {
  export class WrappedRE2 {
    constructor(body: string, ignoreCase: boolean, multiline: boolean, dotAll: boolean)
    ok(): boolean
    match(input: string, start: number, groups: boolean): { index: number }
    delete(): void
  }
}
declare const BROWSER: boolean
