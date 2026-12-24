# frozen_string_literal: true

# Represents Dag pipeline
module Gitlab
  module Ci
    class YamlProcessor
      class Dag
        include TSort

        # Stands in for a needs list that expanded parallel jobs share, so its needs are walked once
        # instead of once per job.
        class SharedNeeds
          attr_reader :names

          def initialize(names)
            @names = names
            @name_set = names.to_set
          end

          def include?(name)
            @name_set.include?(name)
          end
        end

        def self.order(jobs)
          new(jobs).tsort
        end

        def self.check_circular_dependencies!(jobs, shared_needs: false)
          if shared_needs
            check_shared_needs_cycles!(jobs)
          else
            new(jobs).tsort
          end
        rescue TSort::Cyclic => e
          raise ValidationError, "The pipeline has circular dependencies: #{e.message}"
        end

        def initialize(nodes)
          @nodes = nodes
        end

        def tsort_each_child(node, &block)
          return node.names.each(&block) if node.is_a?(SharedNeeds)
          return unless @nodes[node]

          raise TSort::Cyclic, "self-dependency: #{node}" if @nodes[node].include?(node)

          if @nodes[node].is_a?(SharedNeeds)
            yield @nodes[node]
          else
            @nodes[node].each(&block)
          end
        end

        def tsort_each_node(&block)
          @nodes.each_key(&block)
        end

        def self.check_shared_needs_cycles!(jobs)
          shared = {}.compare_by_identity
          nodes = jobs.transform_values { |needs| shared[needs] ||= SharedNeeds.new(needs) }

          new(nodes).each_strongly_connected_component do |component|
            next if component.size == 1

            jobs_in_cycle = component.reject { |node| node.is_a?(SharedNeeds) }

            raise TSort::Cyclic, "topological sort failed: #{jobs_in_cycle.inspect}"
          end
        end
        private_class_method :check_shared_needs_cycles!
      end
    end
  end
end
