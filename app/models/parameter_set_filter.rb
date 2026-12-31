class ParameterSetFilter
  include Mongoid::Document
  field :name, type: String
  field :conditions, type: Array
  belongs_to :simulator
  validates :simulator, presence: true
  validates :conditions, presence: true
  validate :validate_format_of_conditions
  before_validation :cast_values

  NumTypeMatchers = ["eq", "ne", "gt", "gte", "lt", "lte"]
  NumTypeMatcherStrings = ["==", "!=", ">", ">=", "<", "<="]
  StringTypeMatchers = ["match", "start_with", "end_with", "include"]
  ObjectTypeMatchers = ["eq"]
  ObjectTypeMatcherStrings = ["=="]
  SelectionTypeMatchers = ["in"]
  SelectionTypeMatcherStrings = ["is any of"]

  def validate_format_of_conditions
    unless !self.conditions.blank? && self.conditions.is_a?(Array)
      self.errors.add(:conditions, "must be a Array")
      return false
    end

    self.conditions.each do |key,matcher,val|
      pd = simulator.parameter_definition_for(key)
      unless pd
        self.errors.add(:conditions, "#{key} is not a parameter")
        return false
      end
      type = pd.type
      unless supported_matchers(type).include?(matcher)
        self.errors.add(:conditions, "has unknown matcher : #{matcher}")
        return false
      end
      # validate type of a val
      if type == 'String'
        self.errors.add(:conditions, "#{key}: #{val.inspect} must be a #{type}") unless val.is_a?(String)
      elsif type == 'Integer' or type == 'Float'
        self.errors.add(:conditions, "#{key}: #{val.inspect} must be a #{type}") unless val.is_a?(Numeric)
      elsif type == 'Object'
        self.errors.add(:conditions, "#{key}: #{val.inspect} must be a #{type}") unless val.is_a?(Hash)
      elsif type == 'Selection'
        if matcher == "in"
          valid_values = val.is_a?(Array) && val.any? && val.all? {|option| pd.options_array.include?(option)}
          self.errors.add(:conditions, "#{key}: #{val.inspect} must contain one or more valid options") unless valid_values
        else
          self.errors.add(:conditions, "#{key}: #{val.inspect} is not included in options") unless pd.options_array.include?(val)
        end
      end
    end
  end

  #convert format from string to selector
  def parameter_sets
    q = ParameterSet.where(simulator: simulator)
    self.conditions.each do |key,matcher,val|
      h = {}
      type = self.simulator.parameter_definition_for(key).type
      if type == "String"
        h["v.#{key}"] = string_matcher_to_regexp(matcher, val)
      else
        h["v.#{key}"] = (matcher == "eq" ? val : {"$#{matcher}" => val} )
      end
      q = q.where(h)
    end
    q
  end

  def selector
    parameter_sets.selector
  end

  private
  def supported_matchers(type)
    case type
    when "Integer", "Float"
      NumTypeMatchers
    when "String"
      StringTypeMatchers
    when "Object"
      ObjectTypeMatchers
    when "Selection"
      SelectionTypeMatchers + ObjectTypeMatchers
    else
      raise "not supported type"
    end
  end

  def string_matcher_to_regexp(matcher, value)
    case matcher
    when "start_with"
      /\A#{value}/
    when "end_with"
      /#{value}\z/
    when "include"
      /#{value}/
    when "match"
      /\A#{value}\z/
    else
      raise "not supported matcher : #{matcher}"
    end
  end

  def cast_values
    self.conditions.each do |a|
      key,matcher,val = a
      defn = simulator.parameter_definition_for(key)
      type = defn.type
      # cast value to the specified type
      if type == "Selection" && matcher == "in"
        casted_val = val.is_a?(Array) ? val.map {|option| ParametersUtil.cast_value(option, type)} : nil
        self.errors.add(key, "'#{val}' is not a valid selection list") unless casted_val.is_a?(Array) && casted_val.none?(&:nil?)
      else
        casted_val = ParametersUtil.cast_value(val, type)
        self.errors.add(key, "'#{val}' is not valid as a #{type}") if casted_val.nil?
      end
      a[2] = casted_val
    end
  end

  # format a condition into a readable string
  def self.format(condition)
    key,matcher,val = condition
    if idx = self::NumTypeMatchers.index(matcher)
      s = self::NumTypeMatcherStrings[idx]
      return "#{key} #{s} #{val}"
    elsif self::StringTypeMatchers.index(matcher)
      return "#{key} #{matcher} #{val}"
    elsif matcher == "in"
      return "#{key} #{SelectionTypeMatcherStrings.first} #{val.join(', ')}"
    elsif idx = self::ObjectTypeMatchers.index(matcher)
      s = self::ObjectTypeMatcherStrings[idx]
      return "#{key} #{s} #{val}"
    else
      raise "unknown matcher: #{matcher}"
    end
  end
end
