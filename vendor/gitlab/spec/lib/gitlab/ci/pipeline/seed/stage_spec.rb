# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Pipeline::Seed::Stage, feature_category: :pipeline_composition do
  let(:project) { create(:project, :small_repo) }
  let(:pipeline) { create(:ci_pipeline, project: project) }
  let(:job_lookup) { Gitlab::Ci::Pipeline::Seed::JobLookup.new }
  let(:seed_context) { Gitlab::Ci::Pipeline::Seed::Context.new(pipeline, root_variables: []) }

  let(:attributes) do
    { name: 'test',
      index: 0,
      builds: [{ name: 'rspec', scheduling_type: :stage, options: { script: ['test'] } },
        { name: 'spinach', scheduling_type: :stage, options: { script: ['test'] } },
        { name: 'deploy', only: { refs: ['feature'] }, options: { script: ['test'] } }],
      scheduling_type: :stage }
  end

  subject(:stage) do
    described_class.new(seed_context, attributes, job_lookup)
  end

  describe '#size' do
    it 'returns a number of jobs in the stage' do
      expect(stage.size).to eq 2
    end
  end

  describe '#attributes' do
    it 'returns hash attributes of a stage' do
      expect(stage.attributes).to be_a Hash
      expect(stage.attributes)
        .to include(:name, :position, :pipeline, :project)
    end
  end

  describe '#position' do
    let(:attributes) { { name: 'test', index: 3, builds: [] } }

    it 'returns the stage index' do
      expect(stage.position).to eq(3)
    end
  end

  describe '#included?' do
    context 'when it contains builds seeds' do
      let(:attributes) do
        { name: 'test',
          index: 0,
          builds: [{ name: 'deploy', only: { refs: ['master'] } }] }
      end

      it { is_expected.to be_included }
    end

    context 'when it does not contain build seeds' do
      let(:attributes) do
        { name: 'test',
          index: 0,
          builds: [{ name: 'deploy', only: { refs: ['feature'] } }] }
      end

      it { is_expected.not_to be_included }
    end
  end

  describe '#seeds' do
    it 'returns build seeds' do
      expect(stage.seeds).to all(be_a Gitlab::Ci::Pipeline::Seed::Build)
    end

    context 'when every build is excluded by a rules parse error' do
      let(:attributes) do
        {
          name: 'test',
          index: 0,
          builds: [
            {
              name: 'rspec',
              scheduling_type: :stage,
              options: { script: ['test'] },
              rules: [{ changes: { paths: ['README.md'], compare_to: 'invalid-ref' } }]
            }
          ],
          scheduling_type: :stage
        }
      end

      it 'keeps them as failed jobs so the error stays visible', :aggregate_failures do
        expect(stage.seeds.map(&:name)).to contain_exactly('rspec')
        expect(stage).to be_included
        expect(stage.seeds.first).to be_rules_parse_failure
      end
    end

    it 'returns build seeds including valid attributes' do
      expect(stage.seeds.size).to eq 2
      expect(stage.seeds.map(&:attributes)).to all(include(ref: 'master'))
      expect(stage.seeds.map(&:attributes)).to all(include(tag: false))
      expect(stage.seeds.map(&:attributes)).to all(include(project: pipeline.project))
    end

    context 'when a ref is protected' do
      before do
        allow_next_instance_of(Project) do |instance|
          allow(instance).to receive(:protected_for?).and_return(true)
        end
      end

      it 'returns protected builds' do
        expect(stage.seeds.map(&:attributes)).to all(include(protected: true))
      end
    end

    context 'when a ref is not protected' do
      before do
        allow_next_instance_of(Project) do |instance|
          allow(instance).to receive(:protected_for?).and_return(false)
        end
      end

      it 'returns unprotected builds' do
        expect(stage.seeds.map(&:attributes)).to all(include(protected: false))
      end
    end

    it 'filters seeds using only/except policies' do
      expect(stage.seeds.map(&:attributes)).to satisfy do |seeds|
        seeds.any? { |hash| hash.fetch(:name) == 'rspec' }
      end

      expect(stage.seeds.map(&:attributes)).not_to satisfy do |seeds|
        seeds.any? { |hash| hash.fetch(:name) == 'deploy' }
      end
    end
  end

  describe '#seeds_errors' do
    it 'returns all errors from seeds' do
      expect(stage.seeds.first)
        .to receive(:errors).and_return(["build error"])

      expect(stage.errors).to contain_exactly(
        "build error")
    end
  end

  describe '#to_resource' do
    it 'builds a valid stage object with all builds' do
      stage.to_resource.save!

      expect(pipeline.reload.stages.count).to eq 1
      expect(pipeline.reload.builds.count).to eq 2
      expect(pipeline.builds).to all(satisfy { |job| job.stage_id.present? })
      expect(pipeline.builds).to all(satisfy { |job| job.pipeline.present? })
      expect(pipeline.builds).to all(satisfy { |job| job.project.present? })
      expect(pipeline.stages)
        .to all(satisfy { |stage| stage.pipeline.present? })
      expect(pipeline.stages)
        .to all(satisfy { |stage| stage.project.present? })
    end

    it 'can not be persisted without explicit pipeline assignment' do
      stage_resource = stage.to_resource

      pipeline.save!

      expect(stage_resource).not_to be_persisted
      expect(pipeline.reload.stages.count).to eq 0
      expect(pipeline.reload.builds.count).to eq 0
    end
  end
end
