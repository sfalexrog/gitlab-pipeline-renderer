# Minimal substitute for GitLab's fast_spec_helper for dag_spec.rb only.
require 'set'
require 'tsort'
require_relative '../../vendor/gitlab/lib/gitlab/ci/yaml_processor/dag'

# The full processor defines this exception and depends on Rails.
Gitlab::Ci::YamlProcessor::ValidationError = Class.new(StandardError)

# The shared-needs example uses Active Support to construct its fixture.
unless Enumerable.method_defined?(:index_with)
  module Enumerable
    def index_with
      each_with_object({}) { |key, hash| hash[key] = yield(key) }
    end
  end
end

RSpec.configure do |config|
  config.include(Module.new do
    def allow_next_instance_of(klass, &setup)
      allow(klass).to receive(:new).and_wrap_original do |constructor, *args|
        allow(klass).to receive(:new).and_call_original
        constructor.call(*args).tap(&setup)
      end
    end
  end)
end
