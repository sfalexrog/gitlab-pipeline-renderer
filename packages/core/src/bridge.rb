# GitLab's Rule expects a clause factory. Supply repository facts from the
# caller instead of querying Rails models. Keep rule selection in GitLab.
class Gitlab::Ci::Build::Rules::Rule::Clause
  FLAGS = File::FNM_PATHNAME | File::FNM_DOTMATCH | File::FNM_EXTGLOB

  def self.fabricate(type, value)
    return Preview::Changes.new(value) if type == :changes

    new(type, value) if [:if, :exists].include?(type)
  end

  def initialize(type, value)
    @type = type
    @value = value
  end

  def satisfied_by?(files, variables)
    if @type == :if
      statement = Gitlab::Ci::Pipeline::Expression::Statement.new(@value, variables)
      return statement.evaluate.present?
    end

    paths = files.fetch(@type.to_s) { raise "Missing repository data for rules:#{@type}" }
    @value.any? do |glob|
      expanded = glob.gsub(/\$(\w+)/) { |key| variables.fetch($1, key) }
      paths.any? { |path| File.fnmatch?(expanded, path, FLAGS) }
    end
  end
end

module Preview
  def self.rules(data)
    vars = ActiveSupport::HashWithIndifferentAccess.new.merge!(data.fetch('variables'))
    vars['inputs'] = ActiveSupport::HashWithIndifferentAccess.new.merge!(data.fetch('inputs', {}))
    rules = data.fetch('rules').each_with_index.map do |spec, index|
      spec.transform_keys(&:to_sym).merge(preview_index: index + 1)
    end
    evaluator = TracedRules.new(rules, default_when: data.fetch('defaultWhen'))
    result = evaluator.evaluate(data.fetch('files'), vars)
    raise result.errors.join(', ') if result.errors
    { matchedRule: evaluator.index, when: result.when }
  end

  class TracedRules < Gitlab::Ci::Build::Rules
    attr_reader :index

    private

    def match_rule(...)
      super.tap { |rule| @index = rule&.attributes&.fetch(:preview_index) }
    end
  end

  # Limit the expanded size of aliases before converting the tree to JSON.
  def self.check_size(value, remaining = 100_000, depth = 0)
    raise 'Configuration too large or recursive' if depth > 100 || remaining < 1
    remaining -= 1
    case value
    when Array
      value.each { |child| remaining = check_size(child, remaining, depth + 1) }
    when Hash
      value.each_value { |child| remaining = check_size(child, remaining, depth + 1) }
    end
    remaining
  end

  def self.run(request)
    data = JSON.parse(request.to_s)
    result = case data.fetch('op')
             when 'yaml'
               text = data.fetch('yaml')
               tree = Psych.parse_stream(text)
               raise 'Expected a single merged YAML document' if tree.children.size != 1
               tree.each do |node|
                 raise 'Resolve !reference before rendering' if node.tag == '!reference'
               end
               YAML.safe_load(text, aliases: true).tap { |config| check_size(config) }
             when 'rules'
               rules(data)
             when 'dag'
               Gitlab::Ci::YamlProcessor::Dag.order(data.fetch('nodes'))
             end
    JSON.generate({ value: result })
  rescue StandardError => e
    JSON.generate({ previewError: e.message })
  end
end

lambda do |engine|
  Gitlab::UntrustedRegexp.engine = engine
  Preview.method(:run)
end
