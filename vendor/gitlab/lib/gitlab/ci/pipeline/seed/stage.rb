# frozen_string_literal: true

module Gitlab
  module Ci
    module Pipeline
      module Seed
        class Stage < Seed::Base
          include Gitlab::Utils::StrongMemoize

          delegate :size, to: :seeds
          delegate :dig, to: :seeds

          def initialize(context, attributes, job_lookup)
            @context = context
            @pipeline = context.pipeline
            @attributes = attributes

            @builds = attributes.fetch(:builds).map do |build_attributes|
              Seed::Build.new(context, build_attributes, job_lookup, stage_position: position)
            end
          end

          def position
            @attributes.fetch(:index)
          end

          def attributes
            { name: @attributes.fetch(:name),
              position: position,
              pipeline: @pipeline,
              project: @pipeline.project }
          end

          def seeds
            return included_seeds if included_seeds.any?

            # Dropping the stage would discard any rules error its builds recorded.
            @builds.select(&:rules_parse_error?).each(&:mark_rules_parse_failure!)
          end
          strong_memoize_attr :seeds

          def errors
            seeds # must run first: marking there decides whether a build reports its rules error

            @builds.flat_map(&:errors).compact
          end
          strong_memoize_attr :errors

          def included_seeds
            @builds.select(&:included?)
          end
          strong_memoize_attr :included_seeds

          def deployments_count
            seeds.count(&:deployment?)
          end
          strong_memoize_attr :deployments_count

          def included?
            seeds.any?
          end

          def to_resource
            ::Ci::Stage.new(attributes).tap do |stage|
              stage.statuses = seeds.map(&:to_resource)
            end
          end
          strong_memoize_attr :to_resource
        end
      end
    end
  end
end
