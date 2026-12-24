require 'json'
require 'yaml'
require 'strscan'
require 'set'
require 'tsort'

# Only the methods used by the vendored expression classes are needed in this VM.
class Object
  def present?
    return false if nil? || equal?(false)
    return !strip.empty? if is_a?(String)
    !respond_to?(:empty?) || !empty?
  end
end

class String
  def demodulize = split('::').last
  def exclude?(part) = !include?(part)
end

module ActiveSupport
  # JSON always gives us string keys, the form used by the lexer.
  class HashWithIndifferentAccess < Hash
    def [](key) = super(key.to_s)
    def fetch(key, ...) = super(key.to_s, ...)
  end
end

module Gitlab
  module Utils
    module StrongMemoize
      def strong_memoize(key)
        cache = (@memo ||= {})
        cache.fetch(key) { cache[key] = yield }
      end

      def self.included(base)
        def base.strong_memoize_attr(name)
          original = instance_method(name)
          define_method(name) { strong_memoize(name) { original.bind_call(self) } }
        end
      end
    end
  end

  module SafeRequestStore
    def self.fetch(_key) = yield
  end

  class UntrustedRegexp
    class << self
      attr_accessor :engine
    end

    module RubySyntax
      def self.fabricate!(literal)
        match = %r{\A/(.*)/([ismU]*)\z}m.match(literal)
        raise RegexpError unless match
        UntrustedRegexp.new(match[1], match[2])
      end
    end

    def initialize(body, flags)
      @pattern = flags.empty? ? body : "(?#{flags})#{body}"
      raise RegexpError unless UntrustedRegexp.engine.valid(@pattern).to_s == 'true'
    end

    def match?(text)
      UntrustedRegexp.engine.test(@pattern, text).to_s == 'true'
    end
  end
end
