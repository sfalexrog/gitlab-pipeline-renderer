# frozen_string_literal: true

module Gitlab
  module Ci
    module Pipeline
      module Chain
        module Validate
          class Abilities < Chain::Base
            include Chain::Helpers
            include Gitlab::Utils::StrongMemoize

            GL_BUILD_ID_KEY = "glBuildId"

            def perform!
              return error('Project is deleted!') if project.pending_delete?

              return error('Pipelines are disabled!') unless project.builds_enabled?

              return error('You cannot run pipelines before project import is complete.') if project.import_in_progress?

              return error('Insufficient permissions to create a new pipeline') unless allowed_to_create_pipeline?

              unless allowed_to_run_pipeline?
                error("You do not have sufficient permission to run a pipeline on '#{command.ref}'. Please select a different branch or contact your administrator for assistance.")
              end

              return unless push_from_ci?

              Gitlab::AppLogger.info(
                message: "Pipeline creation blocked for CI job token push",
                build_id: command.gitaly_context[GL_BUILD_ID_KEY],
                project_id: project.id
              )
              error('Pipeline creation is not allowed when pushing from CI jobs. This prevents infinite pipeline loops.')
            end

            def break?
              @pipeline.errors.any?
            end

            private

            def allowed_to_create_pipeline?
              Ability.allowed?(current_user, :create_pipeline, command)
            end

            def allowed_to_run_pipeline?
              allowed_to_write_ref?
            end

            def allowed_to_write_ref?
              # This scenarios is when we have a MR from fork but the user has permissions to run
              # a pipeline on the target project. In this case the pipeline is created using the MR ref.
              # We skip the check because MR refs are created internally and there is no ref protection rules
              # applicable to them.
              # Issue: https://gitlab.com/gitlab-org/gitlab/-/issues/378945
              if @command.merge_request_ref? && @command.merge_request&.for_fork?
                true
              elsif @command.merge_request_ref? && @command.merge_request&.for_same_project?
                can_run_pipeline_on_branch?(@command.merge_request.source_branch)
              elsif @command.merge_request_ref? && @command.merge_request.nil?
                false
              elsif @command.branch?
                can_run_pipeline_on_branch?(@command.ref)
              elsif @command.tag?
                can_run_pipeline_on_tag?(@command.ref)
              elsif @command.workload?
                # Allow only pipelines created via a workload source (e.g. duo_workflow);
                # any other source (push, api, trigger) must be rejected to prevent
                # bypassing branch protection via the refs/workloads/* namespace.
                ::Enums::Ci::Pipeline.workload_sources.key?(@command.source&.to_sym)
              else
                true # Allow it for now and we'll reject when we check ref existence
              end
            end

            def user_access
              Gitlab::UserAccess.new(current_user, container: project)
            end
            strong_memoize_attr :user_access

            # @note UserAccess ref checks bypass the composite identity intersection in Ability.allowed?,
            #   so check both principals. A missing counterpart gives a nil-user UserAccess, which denies.
            def ref_accesses
              counterpart =
                if current_user&.composite_identity_enforced?
                  Ability.find_user_for_composite_identity_check(current_user)
                else
                  # Sidekiq reloads the scoped human without the request override, but Chain::Build
                  # still runs the pipeline as the linked service account.
                  pipeline_user = ::Gitlab::Auth::Identity.resolve_composite_identity_actor(current_user)
                  return [user_access] if pipeline_user == current_user

                  pipeline_user
                end

              [user_access, Gitlab::UserAccess.new(counterpart, container: project)]
            end
            strong_memoize_attr :ref_accesses

            def can_run_pipeline_on_branch?(branch)
              ref_accesses.all? { |access| access.can_run_pipeline_on_branch?(branch) }
            end

            def can_run_pipeline_on_tag?(tag)
              ref_accesses.all? { |access| access.can_run_pipeline_on_tag?(tag) }
            end

            def push_from_ci?
              command.gitaly_context&.dig(GL_BUILD_ID_KEY).present?
            end
          end
        end
      end
    end
  end
end

Gitlab::Ci::Pipeline::Chain::Validate::Abilities.prepend_mod_with('Gitlab::Ci::Pipeline::Chain::Validate::Abilities')
