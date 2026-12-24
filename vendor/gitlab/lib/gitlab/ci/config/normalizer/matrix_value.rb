# frozen_string_literal: true

module Gitlab
  module Ci
    class Config
      class Normalizer
        # Reads a single parallel:matrix value, which is either a plain
        # scalar or a `{ value:, alias: }` hash used to shorten the
        # generated job name while keeping the full value in the variable.
        module MatrixValue
          class << self
            def value(element)
              return element[:value] if alias?(element)

              element
            end

            def label(element)
              return element[:alias] if alias?(element)

              element
            end

            def alias?(element)
              element.is_a?(Hash)
            end
          end
        end
      end
    end
  end
end
