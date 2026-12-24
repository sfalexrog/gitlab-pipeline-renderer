# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Gitlab::Ci::Pipeline::Chain::RemoveUnwantedChatJobs do
  let(:project) { create(:project) }

  let(:pipeline) do
    build(:ci_pipeline, project: project)
  end

  let(:command) do
    Gitlab::Ci::Pipeline::Chain::Command.new(
      project: project,
      chat_data: { command: 'echo' },
      yaml_processor_result: instance_double(Gitlab::Ci::YamlProcessor::Result, jobs: { echo: {}, rspec: {} })
    )
  end

  describe '#perform!' do
    subject(:perform) { described_class.new(pipeline, command).perform! }

    it 'removes unwanted jobs for chat pipelines' do
      expect(pipeline).to receive(:chat?).and_return(true)

      perform

      expect(command.yaml_processor_result.jobs.keys).to eq([:echo])
    end

    it 'does not remove any jobs for non chat-pipelines' do
      expect(pipeline).to receive(:chat?).and_return(false)

      perform

      expect(command.yaml_processor_result.jobs.keys).to eq([:echo, :rspec])
    end
  end
end
