// Smoke test the Ruby/JS boundary and GitLab DAG code, without Rails.
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const { DefaultRubyVM } = require("@ruby/wasm-wasi/dist/node");

async function main() {
  const bytes = readFileSync(require.resolve("@ruby/3.4-wasm-wasi/dist/ruby+stdlib.wasm"));
  const { vm } = await DefaultRubyVM(await WebAssembly.compile(bytes));
  console.log(vm.eval("RUBY_DESCRIPTION").toString(), bytes.length, "bytes");
  vm.eval('require "yaml"; require "tsort"; require "set"; require "json"');
  const dag = resolve(__dirname, "../vendor/gitlab/lib/gitlab/ci/yaml_processor/dag.rb");
  vm.eval(readFileSync(dag, "utf8"));

  // Already-selected job names and their prerequisites, not a GitLab CI file.
  const order = vm.eval(`lambda do |text|
    nodes = YAML.safe_load(text.to_s)
    Gitlab::Ci::YamlProcessor::Dag.order(nodes).to_json
  end`);
  const run = yaml => JSON.parse(order.call("call", vm.wrap(yaml)).toString());
  const jobs = run("publish: [verify]\nverify: []");
  assert.deepEqual(jobs, ["verify", "publish"]);
  console.log(jobs);
  assert.throws(() => run("a: [b]\nb: [a]"), /TSort::Cyclic|topological sort failed/);
  console.log("Cycle rejected");
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
