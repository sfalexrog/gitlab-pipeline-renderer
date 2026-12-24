# frozen_string_literal: true

module Gitlab
  module Ci
    module Pipeline
      module Expression
        module Lexeme
          class NotMatches < Lexeme::LogicalOperator
            PATTERN = /\!~/

            def evaluate(variables = {})
              text = @left.evaluate(variables)
              regexp = @right.evaluate(variables)

              return true unless regexp

              # All variables are evaluated as strings, even if they are regexp strings.
              # So, we need to convert them to regexp objects.
              regexp = Lexeme::Pattern.build_and_evaluate(regexp, variables)

              return !regexp.match?(text.to_s) if regexp.is_a?(Gitlab::UntrustedRegexp)

              # A right operand that is not a /pattern/ stays a String and is searched literally.
              regexp.exclude?(text.to_s)
            end

            def self.build(_value, behind, ahead)
              new(behind, ahead)
            end

            def self.precedence
              10 # See: https://ruby-doc.org/core-2.5.0/doc/syntax/precedence_rdoc.html
            end
          end
        end
      end
    end
  end
end
