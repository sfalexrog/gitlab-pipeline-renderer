# frozen_string_literal: true

require 'fast_spec_helper'
require 'tsort'

RSpec.describe Gitlab::Ci::YamlProcessor::Dag, feature_category: :pipeline_composition do
  let(:nodes) { {} }

  subject(:result) { described_class.new(nodes).tsort }

  context 'when it is a regular pipeline' do
    let(:nodes) do
      { 'job_c' => %w[job_b job_d], 'job_d' => %w[job_a], 'job_b' => %w[job_a], 'job_a' => %w[] }
    end

    it 'returns ordered jobs' do
      expect(result).to eq(%w[job_a job_b job_d job_c])
    end
  end

  context 'when there is a circular dependency' do
    let(:nodes) do
      { 'job_a' => %w[job_c], 'job_b' => %w[job_a], 'job_c' => %w[job_b] }
    end

    it 'raises TSort::Cyclic error' do
      expect { result }.to raise_error(TSort::Cyclic, /topological sort failed/)
    end

    context 'when a job has a self-dependency' do
      let(:nodes) do
        { 'job_a' => %w[job_a] }
      end

      it 'raises TSort::Cyclic error' do
        expect { result }.to raise_error(TSort::Cyclic, "self-dependency: job_a")
      end
    end
  end

  context 'when there are some missing jobs' do
    let(:nodes) do
      { 'job_a' => %w[job_d job_f], 'job_b' => %w[job_a job_c job_e] }
    end

    it 'ignores the missing ones and returns in a valid order' do
      expect(result).to eq(%w[job_d job_f job_a job_c job_e job_b])
    end
  end

  describe '.check_circular_dependencies!' do
    subject(:check) { described_class.check_circular_dependencies!(nodes, shared_needs: shared_needs) }

    shared_examples 'circular dependency checks' do
      context 'when there are no cycles' do
        let(:nodes) do
          { 'job_c' => %w[job_b job_d], 'job_d' => %w[job_a], 'job_b' => %w[job_a], 'job_a' => %w[] }
        end

        it 'does not raise' do
          expect { check }.not_to raise_error
        end
      end

      context 'when there is a circular dependency' do
        let(:nodes) do
          { 'job_a' => %w[job_c], 'job_b' => %w[job_a], 'job_c' => %w[job_b] }
        end

        it 'raises a validation error that names the jobs in the cycle' do
          expect { check }.to raise_error(
            Gitlab::Ci::YamlProcessor::ValidationError,
            'The pipeline has circular dependencies: topological sort failed: ["job_a", "job_c", "job_b"]'
          )
        end
      end

      context 'when a job has a self-dependency' do
        let(:nodes) do
          { 'job_0' => %w[], 'job' => %w[job_0 job] }
        end

        it 'raises a validation error that names the job' do
          expect { check }.to raise_error(
            Gitlab::Ci::YamlProcessor::ValidationError,
            'The pipeline has circular dependencies: self-dependency: job'
          )
        end
      end

      context 'when parallel jobs that share a needs list are in a cycle' do
        let(:build_needs) { %w[deploy] }
        let(:nodes) do
          { 'build 1/2' => build_needs, 'build 2/2' => build_needs, 'deploy' => ['build 1/2', 'build 2/2'] }
        end

        it 'raises a validation error that names only jobs' do
          expect { check }.to raise_error(
            Gitlab::Ci::YamlProcessor::ValidationError,
            'The pipeline has circular dependencies: topological sort failed: ["build 1/2", "deploy", "build 2/2"]'
          )
        end
      end

      context 'when some needed jobs are missing' do
        let(:nodes) do
          { 'job_a' => %w[job_d job_f], 'job_b' => %w[job_a job_c job_e] }
        end

        it 'does not raise' do
          expect { check }.not_to raise_error
        end
      end
    end

    context 'with shared_needs' do
      let(:shared_needs) { true }

      it_behaves_like 'circular dependency checks'

      context 'when expanded jobs share a needs list' do
        let(:builds) { Array.new(50) { |i| "build #{i + 1}/50" } }
        let(:nodes) do
          builds.index_with { [] }.merge(Array.new(100) { |i| ["test #{i + 1}/100", builds] }.to_h)
        end

        it 'walks the shared list once instead of once per job' do
          children_walked = 0

          allow_next_instance_of(described_class) do |dag|
            allow(dag).to receive(:tsort_each_child).and_wrap_original do |method, node, &block|
              method.call(node) do |child|
                children_walked += 1
                block.call(child)
              end
            end
          end

          check

          expect(children_walked).to eq(nodes.size + builds.size)
        end
      end
    end

    context 'without shared_needs' do
      let(:shared_needs) { false }

      it_behaves_like 'circular dependency checks'
    end
  end
end
