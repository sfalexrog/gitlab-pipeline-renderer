module Preview
  # GitLab expands existing variable names against a pre-expanded collection.
  # Resolve only references used by this changes clause, keeping unknown names
  # and regexp end anchors intact. Bound expansion even for cyclic inputs.
  class ChangeVariables
    REFERENCE = /\$([a-zA-Z_][a-zA-Z0-9_]*+)|\${\g<1>}|%\g<1>%/
    MAX_BYTES = 10 * 1024 * 1024

    def initialize(variables)
      @variables = variables
      @cache = {}
      @remaining = MAX_BYTES
    end

    def expand(value, stack = [])
      value.gsub(REFERENCE) do |literal|
        key = Regexp.last_match(1)
        raw = @variables[key]
        next literal unless raw.is_a?(String)
        raise 'Circular variable reference in rules:changes' if stack.include?(key)
        raise 'Variable nesting too deep in rules:changes' if stack.length >= 100

        replacement = @cache[key] ||= expand(raw, stack + [key])
        @remaining -= replacement.bytesize
        raise 'Variable expansion too large in rules:changes' if @remaining.negative?

        replacement
      end
    end
  end

  # Keep the upstream Changes#satisfied_by?, glob matcher, and RegexpMatcher.
  # Only adapt the GitLab repository and variable lookup boundaries.
  class Changes < Gitlab::Ci::Build::Rules::Rule::Clause::Changes
    Clause = Gitlab::Ci::Build::Rules::Rule::Clause
    # Project ID and SHA are only used for logging and request cache keys.
    Snapshot = Struct.new(:files, :project_id, :sha)

    def initialize(value)
      super(value.is_a?(Array) ? { paths: value } : value.transform_keys(&:to_sym))
      return unless @globs.key?(:regexp)

      # The entry validator checks the raw pattern even for an unmatched rule.
      if @globs[:regexp].length > Clause::REGEXP_MAX_LENGTH
        raise "rules:changes:regexp is too long (maximum is #{Clause::REGEXP_MAX_LENGTH} characters)"
      end
      Clause.compile_regexp(@globs[:regexp])
    rescue RegexpError => e
      raise "rules:changes:regexp is invalid: #{e.message}"
    end

    def satisfied_by?(files, variables)
      super(Snapshot.new(files), ChangeVariables.new(variables))
    rescue Clause::ParseError => e
      # Ruby's compile error includes the expanded pattern, possibly containing secrets.
      raise unless e.message.start_with?('rules:changes:regexp is invalid:')
      raise Clause::ParseError, 'rules:changes:regexp is invalid after variable expansion'
    end

    private

    def expand_value_nested(value, context)
      context.expand(value)
    end

    # A local preview uses the ref itself as the lookup key, without resolving a SHA.
    def find_compare_to_sha(_pipeline, context)
      context.expand(@globs[:compare_to]) if @globs.key?(:compare_to)
    end

    def find_modified_paths(pipeline, ref)
      files = pipeline.files
      paths = files['byRef']&.[](ref) if ref
      paths ||= files.fetch('changes') { raise 'Missing repository data for rules:changes' }
      raise 'Expected a list of changed paths' unless paths.is_a?(Array) && paths.all?(String)
      paths
    end
  end
end
