# frozen_string_literal: true

module Gitlab
  module Ci
    module Pipeline
      module Seed
        # Finds a job seed by name across all stages with one hash lookup.
        # Stages are assigned after they are built, because they need the lookup to build their jobs.
        class JobLookup
          include Gitlab::Utils::StrongMemoize

          def stages=(stages)
            clear_memoization(:entries)
            @stages = stages
          end

          def find(name, up_to_position:)
            seed, position = entries[name]

            seed if seed && position <= up_to_position
          end

          private

          def entries
            raise 'stages must be assigned before looking up jobs' unless @stages

            @stages.each_with_object({}) do |stage, entries|
              stage.seeds.each { |seed| entries[seed.name] ||= [seed, stage.position] }
            end
          end
          strong_memoize_attr :entries
        end
      end
    end
  end
end
