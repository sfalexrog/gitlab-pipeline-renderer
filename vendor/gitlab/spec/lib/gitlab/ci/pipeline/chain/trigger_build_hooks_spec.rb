# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Pipeline::Chain::TriggerBuildHooks, feature_category: :continuous_integration do
  let_it_be_with_refind(:project) { create(:project) }
  let_it_be(:user) { create(:user) }

  let_it_be(:pipeline) do
    create(:ci_pipeline, project: project, ref: 'master', user: user)
  end

  let(:command) do
    Gitlab::Ci::Pipeline::Chain::Command.new(
      project: project,
      current_user: user,
      origin_ref: 'master')
  end

  let(:step) { described_class.new(pipeline, command) }

  subject(:run_chain) { step.perform! }

  it 'does not break the chain' do
    run_chain

    expect(step.break?).to be false
  end

  context 'when the project has a job webhook and Jira' do
    before do
      create(:project_hook, project: project, job_events: true)
      create(:jira_integration, project: project, job_events: true)
    end

    it 'enqueues the worker without checking integrations', :aggregate_failures do
      expect(project).not_to receive(:has_active_integrations?)
      expect(::Ci::ExecutePipelineBuildHooksWorker).to receive(:perform_async).with(pipeline.id)

      run_chain
    end
  end

  context 'when the project has an integration that handles build events' do
    before do
      create(:datadog_integration, project: project, datadog_ci_visibility: true)
    end

    it 'enqueues ExecutePipelineBuildHooksWorker with pipeline_id' do
      expect(::Ci::ExecutePipelineBuildHooksWorker).to receive(:perform_async).with(pipeline.id)

      run_chain
    end
  end

  context 'when the project only has an integration that ignores build events' do
    before do
      create(:jira_integration, project: project, job_events: true)
    end

    it 'does not enqueue ExecutePipelineBuildHooksWorker' do
      expect(::Ci::ExecutePipelineBuildHooksWorker).not_to receive(:perform_async)

      run_chain
    end

    context 'when skip_unneeded_ci_job_hooks is disabled' do
      before do
        stub_feature_flags(skip_unneeded_ci_job_hooks: false)
      end

      it 'enqueues ExecutePipelineBuildHooksWorker with pipeline_id' do
        expect(::Ci::ExecutePipelineBuildHooksWorker).to receive(:perform_async).with(pipeline.id)

        run_chain
      end
    end
  end

  context 'when the project has no job hooks or integrations' do
    it 'does not enqueue ExecutePipelineBuildHooksWorker' do
      expect(::Ci::ExecutePipelineBuildHooksWorker).not_to receive(:perform_async)

      run_chain
    end
  end
end
