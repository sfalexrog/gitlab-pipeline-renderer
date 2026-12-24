# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Ci::Config::Normalizer::MatrixStrategy, feature_category: :pipeline_composition do
  describe '.applies_to?' do
    subject { described_class.applies_to?(config) }

    context 'with hash that has :matrix key' do
      let(:config) { { matrix: [] } }

      it { is_expected.to be_truthy }
    end

    context 'with hash that does not have :matrix key' do
      let(:config) { { number: [] } }

      it { is_expected.to be_falsey }
    end

    context 'with a number' do
      let(:config) { 5 }

      it { is_expected.to be_falsey }
    end
  end

  describe '.build_from' do
    subject { described_class.build_from('test', config) }

    let(:config) do
      {
        matrix: [
          { 'PROVIDER' => %w[aws], 'STACK' => %w[app1 app2] },
          { 'PROVIDER' => %w[ovh gcp], 'STACK' => %w[app] }
        ]
      }
    end

    it { expect(subject.size).to eq(4) }

    it 'has attributes' do
      expect(subject.map(&:attributes)).to match_array(
        [
          {
            name: 'test: [aws, app1]',
            instance: 1,
            parallel: { total: 4 },
            job_variables: {
              'PROVIDER' => 'aws',
              'STACK' => 'app1'
            }
          },
          {
            name: 'test: [aws, app2]',
            instance: 2,
            parallel: { total: 4 },
            job_variables: {
              'PROVIDER' => 'aws',
              'STACK' => 'app2'
            }
          },
          {
            name: 'test: [ovh, app]',
            instance: 3,
            parallel: { total: 4 },
            job_variables: {
              'PROVIDER' => 'ovh',
              'STACK' => 'app'
            }
          },
          {
            name: 'test: [gcp, app]',
            instance: 4,
            parallel: { total: 4 },
            job_variables: {
              'PROVIDER' => 'gcp',
              'STACK' => 'app'
            }
          }
        ]
      )
    end

    it 'has parallelized name' do
      expect(subject.map(&:name)).to match_array(
        ['test: [aws, app1]', 'test: [aws, app2]', 'test: [gcp, app]', 'test: [ovh, app]']
      )
    end
  end

  describe '#name and #attributes with a value alias' do
    subject(:strategy) { described_class.build_from('build', config).first }

    let(:config) do
      {
        matrix: [
          {
            'OS' => %w[ubuntu],
            'IMAGE' => [{ value: 'registry.example.com/builder-u20:0.0.3', alias: 'u20' }]
          }
        ]
      }
    end

    it 'uses the alias in the generated job name' do
      expect(strategy.name).to eq('build: [ubuntu, u20]')
    end

    it 'resolves job_variables to the full value' do
      expect(strategy.attributes[:job_variables]).to eq(
        'OS' => 'ubuntu',
        'IMAGE' => 'registry.example.com/builder-u20:0.0.3'
      )
    end

    it 'exposes the labels used in the job name' do
      expect(strategy.labels).to eq('OS' => 'ubuntu', 'IMAGE' => 'u20')
    end

    it 'exposes the resolved variables' do
      expect(strategy.resolved_variables).to eq(
        'OS' => 'ubuntu',
        'IMAGE' => 'registry.example.com/builder-u20:0.0.3'
      )
    end
  end
end
