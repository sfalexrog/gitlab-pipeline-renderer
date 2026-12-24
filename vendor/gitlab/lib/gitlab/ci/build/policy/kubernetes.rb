# frozen_string_literal: true

module Gitlab
  module Ci
    module Build
      module Policy
        class Kubernetes < Policy::Specification
          def initialize(spec)
            raise UnknownPolicyError unless spec.to_sym == :active
          end

          def satisfied_by?(pipeline, _context = nil)
            pipeline.has_kubernetes_active?
          end
        end
      end
    end
  end
end
