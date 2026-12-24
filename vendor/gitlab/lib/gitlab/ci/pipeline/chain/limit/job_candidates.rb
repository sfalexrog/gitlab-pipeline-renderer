# frozen_string_literal: true

module Gitlab
  module Ci
    module Pipeline
      module Chain
        module Limit
          # Limits the jobs defined in the config, before `rules` are evaluated for each of them.
          # `ci_pipeline_size` only counts the jobs that `rules` include.
          class JobCandidates < Chain::Base
            include ::Gitlab::Ci::Pipeline::Chain::Helpers
            include ::Gitlab::Utils::StrongMemoize

            def perform!
              return unless exceeded?

              log_exceeded_limit

              return unless enforced?

              error(message, failure_reason: :job_candidates_limit_exceeded)
            end

            def break?
              pipeline.errors.any?
            end

            private

            def exceeded?
              limit > 0 && job_candidates_count > limit
            end

            def limit
              ::Gitlab::CurrentSettings.ci_max_job_candidates_per_pipeline
            end
            strong_memoize_attr :limit

            def enforced?
              Feature.enabled?(:ci_pipeline_job_candidates_limit, project) &&
                Feature.disabled?(:ci_pipeline_job_candidates_limit_override, project.root_namespace, type: :ops)
            end
            strong_memoize_attr :enforced?

            def log_exceeded_limit
              Gitlab::AppJsonLogger.info(
                class_name: self.class.name,
                message: 'job candidates limit exceeded',
                Labkit::Fields::GL_PROJECT_ID => project.id,
                extra: {
                  pipeline_source: pipeline.source,
                  job_candidates_count: job_candidates_count,
                  job_candidates_limit: limit,
                  enforced: enforced?
                }
              )
            end

            def message
              "The number of jobs defined in the configuration (#{job_candidates_count}) " \
                "exceeds the limit of #{limit}. Remove jobs that `rules` always exclude, " \
                "or split the configuration with parent-child pipelines."
            end

            def job_candidates_count
              config_job_candidates_count
            end

            def config_job_candidates_count
              command.yaml_processor_result.jobs.size
            end
          end
        end
      end
    end
  end
end

Gitlab::Ci::Pipeline::Chain::Limit::JobCandidates.prepend_mod
