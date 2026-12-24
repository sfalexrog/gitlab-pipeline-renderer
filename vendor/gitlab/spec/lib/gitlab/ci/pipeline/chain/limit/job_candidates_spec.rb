# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Pipeline::Chain::Limit::JobCandidates, feature_category: :pipeline_composition do
  let_it_be(:project) { create(:project) }

  let(:jobs) { { job1: {}, job2: {}, job3: {} } }
  let(:yaml_processor_result) { instance_double(Gitlab::Ci::YamlProcessor::Result, jobs: jobs) }

  let(:command) do
    Gitlab::Ci::Pipeline::Chain::Command.new(
      project: project,
      origin_ref: 'master',
      yaml_processor_result: yaml_processor_result,
      save_incompleted: false
    )
  end

  let(:pipeline) { build(:ci_pipeline, project: project) }
  let(:step) { described_class.new(pipeline, command) }

  subject(:perform) { step.perform! }

  before do
    stub_feature_flags(ci_pipeline_job_candidates_limit_override: false)
  end

  context 'when the limit is off by default' do
    it 'does not add an error or log' do
      expect(Gitlab::AppJsonLogger).not_to receive(:info)

      perform

      expect(pipeline.errors).to be_empty
      expect(step.break?).to be(false)
    end
  end

  context 'when the job candidates count is within the limit' do
    before do
      stub_application_setting(ci_max_job_candidates_per_pipeline: 3)
    end

    it 'does not add an error or log' do
      expect(Gitlab::AppJsonLogger).not_to receive(:info)

      perform

      expect(pipeline.errors).to be_empty
      expect(step.break?).to be(false)
    end
  end

  context 'when the job candidates count exceeds the limit' do
    before do
      stub_application_setting(ci_max_job_candidates_per_pipeline: 2)
    end

    it 'fails the pipeline' do
      perform

      expect(pipeline.errors.full_messages).to contain_exactly(
        'The number of jobs defined in the configuration (3) exceeds the limit of 2. ' \
          'Remove jobs that `rules` always exclude, or split the configuration with parent-child pipelines.'
      )
      expect(pipeline).to be_job_candidates_limit_exceeded
      expect(step.break?).to be(true)
    end

    it 'logs the job candidates count' do
      expect(Gitlab::AppJsonLogger).to receive(:info).with(
        class_name: described_class.name,
        message: 'job candidates limit exceeded',
        Labkit::Fields::GL_PROJECT_ID => project.id,
        extra: {
          pipeline_source: pipeline.source,
          job_candidates_count: 3,
          job_candidates_limit: 2,
          enforced: true
        }
      )

      perform
    end

    context 'when ci_pipeline_job_candidates_limit is disabled' do
      before do
        stub_feature_flags(ci_pipeline_job_candidates_limit: false)
      end

      it 'logs without failing the pipeline' do
        expect(Gitlab::AppJsonLogger).to receive(:info)
          .with(hash_including(extra: hash_including(enforced: false)))

        perform

        expect(pipeline.errors).to be_empty
        expect(step.break?).to be(false)
      end
    end

    context 'when the override is enabled for the root namespace' do
      before do
        stub_feature_flags(ci_pipeline_job_candidates_limit_override: project.root_namespace)
      end

      it 'logs without failing the pipeline' do
        expect(Gitlab::AppJsonLogger).to receive(:info)
          .with(hash_including(extra: hash_including(enforced: false)))

        perform

        expect(pipeline.errors).to be_empty
        expect(step.break?).to be(false)
      end
    end
  end
end
