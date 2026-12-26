# frozen_string_literal: true

module SimpleQuery
  class GroupHavingClause
    attr_reader :group_fields, :having_conditions

    def initialize(table, model = ActiveRecord::Base)
      @table = table
      @model = model
      @group_fields = []
      @having_conditions = []
    end

    def initialize_copy(source)
      super
      @group_fields = @group_fields.dup
      @having_conditions = @having_conditions.dup
    end

    def add_group(*fields)
      @group_fields.concat(fields.map { |f| @table[f] })
    end

    def add_having(condition)
      clause = WhereClause.new(@table, @model)
      clause.add(condition)
      @having_conditions.concat(clause.conditions)
    end

    def apply_to(query)
      @group_fields.each { |g| query.group(g) }
      query.having(WhereClause.combine(@having_conditions)) if @having_conditions.any?
      query
    end
  end
end
