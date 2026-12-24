# frozen_string_literal: true

module Gitlab
  module Ci
    class Config
      class Normalizer
        class MatrixStrategy
          include Gitlab::Utils::StrongMemoize

          class << self
            def applies_to?(config)
              config.is_a?(Hash) && config.key?(:matrix)
            end

            def build_from(job_name, initial_config)
              config = expand(initial_config[:matrix])
              total = config.size

              config.map.with_index do |vars, index|
                new(job_name, index.next, vars, total)
              end
            end

            # rubocop: disable CodeReuse/ActiveRecord
            def expand(config)
              config.flat_map do |config|
                values = config.values

                values[0]
                  .product(*values.from(1))
                  .map { |vals| config.keys.zip(vals).to_h }
              end
            end
            # rubocop: enable CodeReuse/ActiveRecord
          end

          def initialize(job_name, instance, variables, total)
            @job_name = job_name
            @instance = instance
            @variables = variables.to_h
            @total = total
          end

          def attributes
            {
              name: name,
              instance: instance,
              job_variables: resolved_variables,
              parallel: { total: total }
            }.compact
          end

          def name
            "#{job_name}: [#{labels.values.compact.join(', ')}]"
          end
          strong_memoize_attr :name

          def resolved_variables
            variables.transform_values { |value| MatrixValue.value(value) }
          end
          strong_memoize_attr :resolved_variables

          def labels
            variables.transform_values { |value| MatrixValue.label(value) }
          end
          strong_memoize_attr :labels

          private

          attr_reader :job_name, :instance, :variables, :total
        end
      end
    end
  end
end
