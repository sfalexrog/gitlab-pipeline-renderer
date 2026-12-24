# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Ci::Pipeline::Seed::JobLookup, feature_category: :pipeline_composition do
  let(:build_seed) { instance_double(Gitlab::Ci::Pipeline::Seed::Build, name: 'build') }
  let(:rspec_seed) { instance_double(Gitlab::Ci::Pipeline::Seed::Build, name: 'rspec') }
  let(:deploy_seed) { instance_double(Gitlab::Ci::Pipeline::Seed::Build, name: 'deploy') }

  let(:stages) do
    [
      instance_double(Gitlab::Ci::Pipeline::Seed::Stage, position: 0, seeds: [build_seed]),
      instance_double(Gitlab::Ci::Pipeline::Seed::Stage, position: 1, seeds: []),
      instance_double(Gitlab::Ci::Pipeline::Seed::Stage, position: 2, seeds: [rspec_seed, deploy_seed])
    ]
  end

  subject(:job_lookup) { described_class.new.tap { |lookup| lookup.stages = stages } }

  describe '#find' do
    it 'returns the seed of a job in an earlier stage' do
      expect(job_lookup.find('build', up_to_position: 2)).to eq(build_seed)
    end

    it 'returns the seed of a job in the same stage' do
      expect(job_lookup.find('rspec', up_to_position: 2)).to eq(rspec_seed)
    end

    it 'returns nil for a job in a later stage' do
      expect(job_lookup.find('deploy', up_to_position: 1)).to be_nil
    end

    it 'returns nil for an unknown job' do
      expect(job_lookup.find('unknown', up_to_position: 2)).to be_nil
    end

    context 'when the same job name is in two stages' do
      let(:later_build_seed) { instance_double(Gitlab::Ci::Pipeline::Seed::Build, name: 'build') }

      let(:stages) do
        [
          instance_double(Gitlab::Ci::Pipeline::Seed::Stage, position: 0, seeds: [build_seed]),
          instance_double(Gitlab::Ci::Pipeline::Seed::Stage, position: 1, seeds: [later_build_seed])
        ]
      end

      it 'returns the seed of the earlier stage' do
        expect(job_lookup.find('build', up_to_position: 1)).to eq(build_seed)
      end
    end

    context 'when stages have not been assigned' do
      subject(:job_lookup) { described_class.new }

      it 'raises instead of reporting every job as missing' do
        expect { job_lookup.find('build', up_to_position: 0) }.to raise_error(RuntimeError, /stages must be assigned/)
      end
    end

    context 'when stages are reassigned after a lookup' do
      it 'finds jobs in the new stages' do
        expect(job_lookup.find('build', up_to_position: 2)).to eq(build_seed)

        job_lookup.stages = []

        expect(job_lookup.find('build', up_to_position: 2)).to be_nil
      end
    end

    it 'reads the seeds of each stage only once' do
      3.times { job_lookup.find('deploy', up_to_position: 2) }

      expect(stages).to all(have_received(:seeds).once)
    end
  end
end
