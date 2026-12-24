# frozen_string_literal: true

module Gitlab
  module Ci
    module Variables
      class Builder
        include ::Gitlab::Utils::StrongMemoize

        def initialize(pipeline)
          @pipeline = pipeline
          @pipeline_variables_builder = Builder::Pipeline.new(pipeline)
          @instance_variables_builder = Builder::Instance.new
          @project_variables_builder = Builder::Project.new(project)
          @group_variables_builder = Builder::Group.new(project&.group)
          @release_variables_builder = Builder::Release.new(release)
        end

        # When adding new variables, consider either adding or commenting out them in the following methods:
        # - scoped_variables_for_pipeline_seed
        def scoped_variables(job, environment:, dependencies:)
          Gitlab::Ci::Variables::Collection.new.tap do |variables|
            if pipeline.only_workload_variables?
              # predefined_project_variables includes things like $CI_PROJECT_PATH which are used by the runner to clone
              # the repo
              variables.concat(project.predefined_project_variables)

              # yaml_variables is how we inject dynamic configuration into a workload
              variables.concat(job.yaml_variables)

              variables.concat(
                user_defined_variables(
                  options: job.options,
                  environment: environment,
                  protected_ref: protected_ref_for_job?(job),
                  job_variables: job.manual_variables
                )
              )
              next
            end

            variables.concat(predefined_variables(job, environment))
            variables.concat(project.predefined_variables)
            variables.concat(pipeline_variables_builder.predefined_variables)
            variables.concat(predefined_traceparent_variables(job))
            variables.concat(job.runner.predefined_variables) if job.runnable? && job.runner
            variables.concat(kubernetes_variables_from_job(environment: environment, job: job))
            variables.concat(job.yaml_variables)
            variables.concat(user_variables(job.user))
            variables.concat(job.dependency_variables) if dependencies
            variables.concat(
              user_defined_variables(
                options: job.options,
                environment: environment,
                protected_ref: protected_ref_for_job?(job),
                job_variables: job.manual_variables
              )
            )
            variables.concat(release_variables)
          end
        end

        def scoped_variables_for_pipeline_seed(job_attr, environment:, kubernetes_namespace:, user:, trigger:)
          Gitlab::Ci::Variables::Collection.new.tap do |variables|
            if pipeline.only_workload_variables?
              # predefined_project_variables includes things like $CI_PROJECT_PATH which are used by the runner to clone
              # the repo
              variables.concat(project.predefined_project_variables)

              # yaml_variables is how we inject dynamic configuration into a workload
              variables.concat(job_attr[:yaml_variables])

              # NOTE: We never include user_defined_variables in pipeline_seed as the workload object has not been
              # persisted yet
              next
            end

            variables.concat(predefined_variables_from_job_attr(job_attr, environment, trigger))
            variables.concat(project.predefined_variables)
            variables.concat(pipeline_variables_builder.predefined_variables)
            # predefined_traceparent_variables: No need because job.id is not available in the Seed step.
            # job.runner.predefined_variables: No need because it's not available in the Seed step.
            variables.concat(kubernetes_variables_from_attr(environment: environment, kubernetes_namespace: kubernetes_namespace))
            variables.concat(job_attr[:yaml_variables])
            variables.concat(user_variables(user))
            # job.dependency_variables: No need because dependencies are not in the Seed step.
            # The job doesn't exist yet. It will be created with `protected: pipeline.protected_ref?`.
            variables.concat(user_defined_variables(options: job_attr[:options], environment: environment, protected_ref: protected_ref?))
            variables.concat(release_variables)
          end
        end

        def config_variables
          Gitlab::Ci::Variables::Collection.new.tap do |variables|
            break variables unless project
            next if pipeline.only_workload_variables?

            variables.concat(project.predefined_variables)
            variables.concat(pipeline_variables_builder.predefined_variables)
            variables.concat(user_defined_variables(options: {}, environment: nil, protected_ref: protected_ref?))
          end
        end

        def kubernetes_variables(environment:, token:, kubernetes_namespace:, protected_ref:)
          ::Gitlab::Ci::Variables::Collection.new.tap do |collection|
            # NOTE: deployment_variables will be removed as part of cleanup for
            # https://gitlab.com/groups/gitlab-org/configure/-/epics/8
            # Until then, we need to make both the old and the new KUBECONFIG contexts available
            collection.concat(deployment_variables(environment, kubernetes_namespace))
            collection.concat(
              kubeconfig_variables(environment, kubernetes_namespace, token, collection['KUBECONFIG']&.value, protected_ref)
            )
          end
        end

        def deployment_variables(environment, kubernetes_namespace)
          strong_memoize_with(:deployment_variables, environment, kubernetes_namespace) do
            next [] unless environment

            project.deployment_variables(
              environment: environment,
              kubernetes_namespace: kubernetes_namespace
            )
          end
        end

        def kubeconfig_variables(environment, kubernetes_namespace, token, kubeconfig_yaml, protected_ref)
          # kubernetes_namespace is part of the cache key because the value of KUBECONFIG depends on it.
          # And we don't want to use `kubeconfig_yaml` in the cache key because it can be too large.
          strong_memoize_with(:kubeconfig_variables, environment, token, kubernetes_namespace, protected_ref) do
            template = ::Ci::GenerateKubeconfigService
              .new(pipeline, token: token, environment: environment, protected_ref: protected_ref)
              .execute
            template.merge_yaml(kubeconfig_yaml) if kubeconfig_yaml.present?

            next [] unless template.valid?

            ::Gitlab::Ci::Variables::Collection.new.tap do |collection|
              collection.append(key: 'KUBECONFIG', value: template.to_yaml, public: false, file: true)
            end
          end
        end

        def user_variables(user)
          Gitlab::Ci::Variables::Collection.new.tap do |variables|
            break variables if user.blank?

            variables.append(key: 'GITLAB_USER_ID', value: user.id.to_s)
            variables.append(key: 'GITLAB_USER_EMAIL', value: user.email)
            variables.append(key: 'GITLAB_USER_LOGIN', value: user.username)
            variables.append(key: 'GITLAB_USER_NAME', value: user.name)
          end
        end

        def secret_instance_variables(protected_ref: protected_ref?, only: nil)
          strong_memoize_with(:secret_instance_variables, protected_ref) do
            instance_variables_builder
              .secret_variables(protected_ref: protected_ref, only: only)
          end
        end

        def secret_group_variables(environment:, protected_ref: protected_ref?, only: nil)
          strong_memoize_with(:secret_group_variables, environment, protected_ref) do
            group_variables_builder
              .secret_variables(
                environment: environment,
                protected_ref: protected_ref,
                only: only
              )
          end
        end

        def secret_project_variables(environment:, protected_ref: protected_ref?, only: nil)
          strong_memoize_with(:secret_project_variables, environment, protected_ref) do
            project_variables_builder
              .secret_variables(
                environment: environment,
                protected_ref: protected_ref,
                only: only
              )
          end
        end

        def release_variables
          strong_memoize(:release_variables) do
            release_variables_builder.variables
          end
        end

        private

        attr_reader :pipeline, :pipeline_variables_builder, :instance_variables_builder, :project_variables_builder,
          :group_variables_builder, :release_variables_builder

        delegate :project, to: :pipeline

        def predefined_variables(job, environment)
          Gitlab::Ci::Variables::Collection.new.tap do |variables|
            variables.append(key: 'CI_JOB_NAME', value: job.name)
            variables.append(key: 'CI_JOB_NAME_SLUG', value: job_name_slug(job.name))
            variables.append(key: 'CI_JOB_GROUP_NAME', value: Gitlab::Utils::Job.group_name(job.name))
            variables.append(key: 'CI_JOB_STAGE', value: job.stage_name)
            variables.append(key: 'CI_JOB_MANUAL', value: 'true') if job.action?
            json_tags = job.tag_list.to_a.map { |tag| Gitlab::Json.generate(tag) }
            variables.append(key: 'CI_JOB_TAGS', value: "[#{json_tags.join(', ')}]")

            if job.pipeline.trigger_id
              variables.append(key: 'CI_PIPELINE_TRIGGERED', value: 'true')
              variables.append(key: 'CI_TRIGGER_SHORT_TOKEN', value: job.trigger_short_token)
            end

            if job.options&.include?(:instance)
              variables.append(key: 'CI_NODE_INDEX', value: job.options[:instance].to_s)
            end

            variables.append(key: 'CI_NODE_TOTAL', value: Gitlab::Utils::Job.node_total(job.options).to_s)

            if environment.present?
              variables.append(key: 'CI_ENVIRONMENT_NAME', value: environment)
              variables.append(key: 'CI_ENVIRONMENT_ACTION', value: job.environment_action)
              variables.append(key: 'CI_ENVIRONMENT_TIER', value: job.environment_tier)
              variables.append(key: 'CI_ENVIRONMENT_URL', value: job.environment_url) if job.environment_url
            end
          end
        end

        def predefined_variables_from_job_attr(job_attr, environment, trigger)
          Gitlab::Ci::Variables::Collection.new.tap do |variables|
            variables.append(key: 'CI_JOB_NAME', value: job_attr[:name])
            variables.append(key: 'CI_JOB_NAME_SLUG', value: job_name_slug(job_attr[:name]))
            variables.append(key: 'CI_JOB_GROUP_NAME', value: Gitlab::Utils::Job.group_name(job_attr[:name]))
            variables.append(key: 'CI_JOB_STAGE', value: job_attr[:stage])

            if ::Ci::Processable::ACTIONABLE_WHEN.include?(job_attr[:when])
              variables.append(key: 'CI_JOB_MANUAL', value: 'true')
            end

            variables.append(key: 'CI_PIPELINE_TRIGGERED', value: 'true') if trigger
            variables.append(key: 'CI_TRIGGER_SHORT_TOKEN', value: trigger.trigger_short_token) if trigger

            if job_attr[:options]&.include?(:instance)
              variables.append(key: 'CI_NODE_INDEX', value: job_attr[:options][:instance].to_s)
            end

            variables.append(key: 'CI_NODE_TOTAL', value: Gitlab::Utils::Job.node_total(job_attr[:options]).to_s)

            if environment.present?
              variables.append(key: 'CI_ENVIRONMENT_NAME', value: environment)

              if job_attr[:options].present?
                variables.append(key: 'CI_ENVIRONMENT_ACTION', value: environment_action_from_job_options(job_attr[:options]))

                variables.append(
                  persisted_environment_fallback('CI_ENVIRONMENT_TIER', job_attr[:options].dig(:environment, :deployment_tier)) do
                    persisted_environment(environment).try(:tier)
                  end
                )
                variables.append(
                  persisted_environment_fallback('CI_ENVIRONMENT_URL', job_attr[:options].dig(:environment, :url)) do
                    persisted_environment(environment).try(:external_url)
                  end
                )
              end
            end
          end
        end

        def predefined_traceparent_variables(job)
          Gitlab::Ci::Variables::Collection.new.tap do |variables|
            next if pipeline.id.blank? || job.id.blank?

            root_id = strong_memoize(:root_ancestor_id) { pipeline.root_ancestor&.id || pipeline.id }
            traceparent = Gitlab::Ci::TraceContext.build_traceparent(root_id, job.id, traceparent_span_kind)

            variables.append(key: 'CI_TRACEPARENT', value: traceparent)
            variables.append(key: 'CI_TRACESTATE', value: "gitlab=pipeline:#{pipeline.id};job:#{job.id}")
          end
        end

        def traceparent_span_kind
          strong_memoize(:traceparent_span_kind) do
            if Feature.enabled?(:ci_traceparent_export_span_id, project)
              Gitlab::Ci::TraceContext::EXPORT_JOB_SPAN_KIND
            else
              :default
            end
          end
        end

        def pipeline_schedule_variables
          strong_memoize(:pipeline_schedule_variables) do
            variables = if pipeline.pipeline_schedule
                          pipeline.pipeline_schedule.job_variables
                        else
                          []
                        end

            Gitlab::Ci::Variables::Collection.new(variables)
          end
        end

        def kubernetes_variables_from_attr(environment:, kubernetes_namespace:)
          kubernetes_variables(
            environment: environment,
            token: nil,
            kubernetes_namespace: kubernetes_namespace,
            protected_ref: pipeline.protected_ref?
          )
        end

        def kubernetes_variables_from_job(environment:, job:)
          kubernetes_variables(
            environment: environment,
            token: job.try(:token),
            # Not `protected_ref_for_job?`: EE overrides the builder's `protected_ref?` to false for
            # on-demand DAST, and agent access has always used the pipeline's ref check.
            protected_ref: !!job.protected? && pipeline.protected_ref?,
            kubernetes_namespace: environment ? job.expanded_kubernetes_namespace : nil
            # environment.nil? means also that this is called from `simple_variables`.
          )
        end

        def user_defined_variables(options:, environment:, protected_ref:, job_variables: nil)
          only = (pipeline.workload&.included_ci_variable_names || [] if pipeline.only_workload_variables?)

          Gitlab::Ci::Variables::Collection.new.tap do |variables|
            variables.concat(secret_instance_variables(protected_ref: protected_ref, only: only))
            variables.concat(secret_group_variables(environment: environment, protected_ref: protected_ref, only: only))
            variables.concat(secret_project_variables(environment: environment, protected_ref: protected_ref, only: only))

            next if pipeline.only_workload_variables?

            variables.concat(run_variables(options: options, job_variables: job_variables))
          end
        end

        # Variables supplied when a pipeline or job is run, rather than stored in CI/CD settings.
        def run_variables(options:, job_variables:) # rubocop:disable Lint/UnusedMethodArgument -- options will be used in EE
          Gitlab::Ci::Variables::Collection.new
            .concat(pipeline.variables)
            .concat(pipeline_schedule_variables)
            .concat(job_variables)
        end

        def job_name_slug(job_name)
          job_name && Gitlab::Utils.slugify(job_name)
        end

        def protected_ref?
          strong_memoize(:protected_ref) do
            pipeline.protected_ref?
          end
        end

        # A job's protection is stored at creation, but the ref can change protection later.
        def protected_ref_for_job?(job)
          !!job.protected? && protected_ref?
        end

        def release
          return unless @pipeline.tag?

          project.releases.find_by_tag(@pipeline.ref)
        end

        def environment_action_from_job_options(options)
          options.fetch(:environment, {}).fetch(:action, 'start')
        end

        # @note With one environment name per job, an eager lookup is one query per seeded job, also for jobs
        #   that rules drop. Seed rarely reads these values, so load the environment only when one is read.
        def persisted_environment_fallback(key, value, &fallback)
          return { key: key, value: value } if value
          return { key: key, value: yield } unless lazy_persisted_environment?

          { key: key, lazy: true, value: fallback }
        end

        def lazy_persisted_environment?
          Feature.enabled?(:ci_variables_lazy_persisted_environment, project, type: :gitlab_com_derisk)
        end
        strong_memoize_attr :lazy_persisted_environment?

        def persisted_environment(environment)
          strong_memoize_with(:persisted_environment, environment) do
            project.batch_loaded_environment_by_name(environment)
          end
        end
      end
    end
  end
end

Gitlab::Ci::Variables::Builder.prepend_mod_with('Gitlab::Ci::Variables::Builder')
