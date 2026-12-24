# frozen_string_literal: true

module Gitlab
  module Ci
    class Config
      class Normalizer
        include Gitlab::Utils::StrongMemoize

        NeedsSizeLimitError = Class.new(StandardError)

        def initialize(jobs_config, needs_size_limit: nil)
          @jobs_config = jobs_config
          @needs_size_limit = needs_size_limit
          @errors = []
          @expanded_needs = {}
        end

        def normalize_jobs
          return {} unless @jobs_config
          return @jobs_config if parallelized_jobs.empty? && !@needs_size_limit

          @jobs_config.each_with_object({}) do |(job_name, config), normalized_jobs|
            if parallelized_jobs.key?(job_name)
              parallelized_jobs[job_name].each do |job|
                expanded_config = config.deep_merge(job.attributes)
                normalized_jobs[job.name.to_sym] = normalize_job(job_name, expanded_config)
              end
            else
              normalized_jobs[job_name] = normalize_job(job_name, config)
            end
          end
        rescue NeedsSizeLimitError => e
          @errors << e.message

          {}
        end

        # Deduplicate errors since multiple matrix jobs may generate identical errors
        # for the same missing matrix variable
        def errors
          @errors.uniq
        end

        # Returns a mapping of original job names to their normalized (expanded) names
        # for jobs that use parallel:matrix or parallel:N
        # Example: { build: ["build: [aws]", "build: [gcp]"], test: ["test 1/3", "test 2/3", "test 3/3"] }
        def job_name_mappings
          return {} unless @jobs_config

          parallelized_jobs.transform_values { |jobs| jobs.map(&:name) }
        end
        strong_memoize_attr :job_name_mappings

        private

        attr_reader :project

        def normalize_job(job_name, config)
          interpolated_needs = apply_matrix_interpolation(job_name, config)
          config[:needs] = interpolated_needs if interpolated_needs

          config[:dependencies] = expand_parallelized_job_names(config[:dependencies]) if config[:dependencies]

          job_needs = config.dig(:needs, :job)

          if job_needs
            config[:needs] = config[:needs].merge(job: expanded_needs(job_needs))

            check_needs_size!(config)
          end

          config
        end

        def check_needs_size!(config)
          return unless @needs_size_limit

          needs_size = config.dig(:needs, :job).size

          return if needs_size <= @needs_size_limit

          raise NeedsSizeLimitError,
            "#{config[:name]}: one job can only need #{@needs_size_limit} others, " \
              "but you have listed #{needs_size}. See needs keyword documentation for more details"
        end

        # Jobs with equal needs, like the jobs of one matrix, share one frozen list
        # instead of each building its own copy of every expanded need.
        def expanded_needs(job_needs)
          @expanded_needs[job_needs] ||= expand_parallelized_needs(job_needs).each(&:freeze).freeze
        end

        def apply_matrix_interpolation(job_name, config)
          return unless config[:job_variables] && config[:needs]

          interpolator = Interpolation::MatrixInterpolator.new(config[:job_variables])
          interpolated_needs = interpolator.interpolate(config[:needs])

          if interpolator.errors.empty?
            interpolated_needs
          else
            job_errors = interpolator.errors.map { |error| "#{job_name} job: #{error}" }

            @errors.concat(job_errors)

            nil
          end
        end

        def expand_parallelized_job_names(job_names)
          job_names.flat_map do |job_name|
            parallelized_jobs[job_name.to_sym]&.map(&:name) || job_name
          end
        end

        def expand_parallelized_needs(job_needs)
          job_needs.flat_map do |job_need|
            job_need_name = job_need[:name].to_sym

            all_jobs = parallelized_jobs[job_need_name]

            if all_jobs
              if job_need.key?(:parallel)
                all_jobs = matched_parallelized_needs(job_need_name, job_need[:parallel], all_jobs)
              end

              all_jobs.map { |job| job_need.except(:parallel).merge(name: job.name) }
            else
              job_need
            end
          end
        end

        # Resolves a `needs:parallel` subset (which never has value aliases) against
        # the target job's actually generated parallel jobs, matching either the
        # real value or its alias, so needs keep working when the target uses aliases.
        def matched_parallelized_needs(job_need_name, needs_parallel_config, all_jobs)
          needed = parallelize_job_config(job_need_name, needs_parallel_config)
          return needed unless aliased_jobs?(all_jobs)

          # A need can list both the alias and the full value of the same job.
          needed.map { |need| find_matching_job(need, all_jobs) || need }.uniq(&:name)
        end

        def aliased_jobs?(all_jobs)
          all_jobs.any? { |job| job.respond_to?(:labels) && job.labels != job.resolved_variables }
        end

        # A real value wins over an alias, as an alias can equal another entry's value.
        def find_matching_job(need, all_jobs)
          candidates = all_jobs.select do |job|
            job.respond_to?(:resolved_variables) &&
              job.resolved_variables.keys.sort == need.resolved_variables.keys.sort
          end

          candidates.find { |job| job.resolved_variables == need.resolved_variables } ||
            candidates.find do |job|
              need.resolved_variables.all? do |key, value|
                job.resolved_variables[key] == value || job.labels[key] == value
              end
            end
        end

        def parallelized_jobs
          strong_memoize(:parallelized_jobs) do
            @jobs_config.each_with_object({}) do |(job_name, config), hash|
              next unless config[:parallel]

              hash[job_name] = parallelize_job_config(job_name, config[:parallel])
            end
          end
        end

        def parallelize_job_config(name, config)
          Normalizer::Factory.new(name, config).create
        end
      end
    end
  end
end
