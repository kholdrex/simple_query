# frozen_string_literal: true

module SimpleQuery
  class Builder
    include SimpleQuery::Stream::PostgresStream
    include SimpleQuery::Stream::MysqlStream

    PLAIN_STRING_TYPES = [ActiveModel::Type::String, ActiveModel::Type::ImmutableString].freeze

    attr_reader :model, :arel_table

    def initialize(source)
      @model = source
      @arel_table = @model.arel_table

      @selects = []
      @wheres = WhereClause.new(@arel_table, @model)
      @joins = JoinClause.new
      @group_having = GroupHavingClause.new(@arel_table, @model)
      @orders = OrderClause.new(@arel_table)
      @limits = LimitOffsetClause.new
      @distinct_flag = DistinctClause.new
      @aggregations = AggregationClause.new(@arel_table, @model)

      @read_model_class = nil
      @result_structs = {}
    end

    def initialize_copy(source)
      super
      @selects = @selects.dup
      @wheres = @wheres.dup
      @joins = @joins.dup
      @group_having = @group_having.dup
      @orders = @orders.dup
      @limits = @limits.dup
      @distinct_flag = @distinct_flag.dup
      @aggregations = @aggregations.dup
      @build_query = nil
      @cached_sql = nil
      @result_structs = {}
    end

    def select(*fields)
      spawn { @selects.concat(fields.map { |field| parse_select_field(field) }) }
    end

    def where(condition)
      spawn { @wheres.add(condition) }
    end

    def join(table1, table2, foreign_key:, primary_key:, type: :inner)
      spawn { @joins.add(table1, table2, foreign_key: foreign_key, primary_key: primary_key, join_type: type) }
    end

    def left_join(table1, table2, foreign_key:, primary_key:)
      join(table1, table2, foreign_key: foreign_key, primary_key: primary_key, type: :left)
    end

    def right_join(table1, table2, foreign_key:, primary_key:)
      join(table1, table2, foreign_key: foreign_key, primary_key: primary_key, type: :right)
    end

    def full_join(table1, table2, foreign_key:, primary_key:)
      join(table1, table2, foreign_key: foreign_key, primary_key: primary_key, type: :full)
    end

    def order(order_conditions)
      spawn { @orders.add(order_conditions) }
    end

    def limit(number)
      spawn { @limits.with_limit(number) }
    end

    def offset(number)
      spawn { @limits.with_offset(number) }
    end

    def distinct
      spawn { @distinct_flag.set_distinct }
    end

    def group(*fields)
      spawn { @group_having.add_group(*fields) }
    end

    def having(condition)
      spawn { @group_having.add_having(condition) }
    end

    # Aggregation methods
    def count(column = nil, alias_name: nil)
      spawn { @aggregations.count(column, alias_name: alias_name) }
    end

    def sum(column, alias_name: nil)
      spawn { @aggregations.sum(column, alias_name: alias_name) }
    end

    def avg(column, alias_name: nil)
      spawn { @aggregations.avg(column, alias_name: alias_name) }
    end

    def min(column, alias_name: nil)
      spawn { @aggregations.min(column, alias_name: alias_name) }
    end

    def max(column, alias_name: nil)
      spawn { @aggregations.max(column, alias_name: alias_name) }
    end

    def variance(column, alias_name: nil)
      spawn { @aggregations.variance(column, alias_name: alias_name) }
    end

    def stddev(column, alias_name: nil)
      spawn { @aggregations.stddev(column, alias_name: alias_name) }
    end

    def group_concat(column, separator: ",", alias_name: nil)
      spawn { @aggregations.group_concat(column, separator: separator, alias_name: alias_name) }
    end

    def custom_aggregation(expression, alias_name)
      spawn { @aggregations.custom(expression, alias_name) }
    end

    # Convenience methods for common aggregation patterns
    def total_count(alias_name: "total")
      count(alias_name: alias_name)
    end

    def stats(column, alias_prefix: nil)
      prefix = alias_prefix || column.to_s
      count(alias_name: "#{prefix}_count")
        .sum(column, alias_name: "#{prefix}_sum")
        .avg(column, alias_name: "#{prefix}_avg")
        .min(column, alias_name: "#{prefix}_min")
        .max(column, alias_name: "#{prefix}_max")
    end

    # Method to get first/top record by column
    def first_by(column, alias_name: nil)
      alias_name ||= "first_#{column}"
      custom_aggregation("FIRST_VALUE(#{resolve_column_name(column)}) OVER (ORDER BY #{resolve_column_name(column)})",
                         alias_name)
    end

    # Method to get last/bottom record by column
    def last_by(column, alias_name: nil)
      alias_name ||= "last_#{column}"
      custom_aggregation("LAST_VALUE(#{resolve_column_name(column)}) OVER (ORDER BY #{resolve_column_name(column)} " \
                         "ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)",
                         alias_name)
    end

    # Percentage calculations
    def percentage_of_total(column, alias_name: nil)
      alias_name ||= "#{column}_percentage"
      column_expr = resolve_column_name(column)
      expression = "ROUND((#{column_expr} * 100.0 / SUM(#{column_expr}) OVER ()), 2)"
      custom_aggregation(expression, alias_name)
    end

    def map_to(klass)
      spawn { @read_model_class = klass }
    end

    def bulk_update(set:)
      validate_bulk_update_scope!

      set_sql = SetClause.new(set, @model).to_sql
      raise ArgumentError, "No columns to update" if set_sql.empty?

      update = Arel::UpdateManager.new
      update.table(@arel_table)
      update.set(Arel.sql(set_sql))
      condition = @wheres.to_arel
      update.where(condition) if condition

      connection.execute(compile_sql(update))
    end

    def stream_each(batch_size: 1000, &block)
      validate_stream_batch_size!(batch_size)

      adapter_name = connection.adapter_name
      adapter = adapter_name.downcase
      if adapter.include?("postgres")
        stream_each_postgres(batch_size, &block)
      elsif adapter.include?("mysql")
        stream_each_mysql(&block)
      else
        message = "stream_each is only implemented for PostgreSQL and MySQL adapters " \
                  "(current adapter: #{adapter_name})"
        raise UnsupportedAdapterError, message
      end
    end

    def execute
      records = connection.select_all(cached_sql)
      records.rows.map(&record_builder(records.columns, records.column_types))
    end

    def lazy_execute
      Enumerator.new do |yielder|
        records = connection.select_all(cached_sql)
        build = record_builder(records.columns, records.column_types)
        records.rows.each { |row| yielder << build.call(row) }
      end
    end

    def build_query
      @build_query ||= begin
        query = Arel::SelectManager.new(Arel::Table.engine)
        query.from(@arel_table)
        query.project(*build_select_expressions)
        @distinct_flag.apply_to(query)
        condition = @wheres.to_arel
        query.where(condition) if condition
        @joins.apply_to(query)
        @group_having.apply_to(query)
        @orders.apply_to(query)
        @limits.apply_to(query)
      end
    end

    private

    def validate_stream_batch_size!(batch_size)
      return if batch_size.is_a?(Integer) && batch_size.positive?

      raise ArgumentError, "stream_each batch_size must be a positive Integer"
    end

    def validate_bulk_update_scope!
      unsupported = []
      unsupported << "joins" if @joins.joins.any?
      unsupported << "limit/offset" if @limits.limit_value || @limits.offset_value
      unsupported << "group/having" if @group_having.group_fields.any? || @group_having.having_conditions.any?
      return if unsupported.empty?

      raise ArgumentError, "bulk_update only supports where conditions (found #{unsupported.join(", ")})"
    end

    def build_select_expressions
      expressions = []

      # Add regular selects
      if @selects.any?
        expressions.concat(@selects)
      elsif @aggregations.empty?
        # Only use * if no aggregations and no explicit selects
        expressions << @arel_table[Arel.star]
      end

      # Add aggregation expressions
      expressions.concat(@aggregations.to_arel_expressions)

      expressions
    end

    def connection
      @model.connection
    end

    # Compiles with the model's own connection, inlining any bind values.
    def compile_sql(arel)
      connection.unprepared_statement { connection.to_sql(arel) }
    end

    # Chained methods return a modified copy, so a builder can be shared and branched like a relation.
    def spawn(&block)
      copy = dup
      copy.instance_exec(&block)
      copy
    end

    def cached_sql
      @cached_sql ||= compile_sql(build_query)
    end

    # Returns a callable that turns one row array into a result object. Types and the result class are
    # resolved once per result set, so each row only pays for the casts it needs.
    def record_builder(columns, column_types = {})
      casts = column_casts(result_types(columns, column_types))
      if @read_model_class
        read_model_builder(columns, casts)
      else
        struct = result_struct(columns)
        ->(row) { struct.new(*cast_row(row, casts)) }
      end
    end

    def read_model_builder(columns, casts)
      klass = @read_model_class
      # The last column wins when names repeat, as with a Hash row.
      column_index = columns.each_with_index.to_h
      ivars = klass.attributes.filter_map do |attr_name, col_name|
        idx = column_index[col_name]
        [:"@#{attr_name}", idx] if idx
      end

      lambda do |row|
        values = cast_row(row, casts)
        obj = klass.allocate
        ivars.each { |ivar, idx| obj.instance_variable_set(ivar, values[idx]) }
        obj
      end
    end

    # [index, type, plain_string] for every column that may need a cast. Drivers already return
    # strings for string columns, so plain string types only cast values that are not strings yet.
    def column_casts(types)
      types.each_with_index.filter_map do |type, i|
        next if type.equal?(ActiveRecord::Type.default_value)

        [i, type, PLAIN_STRING_TYPES.include?(type.class)]
      end
    end

    # Copies the row before the first cast so a result cached by ActiveRecord's query cache is never modified.
    def cast_row(row, casts)
      values = row
      casts.each do |i, type, plain_string|
        value = row[i]
        next if plain_string && (value.nil? || value.is_a?(::String))

        values = row.dup if values.equal?(row)
        values[i] = type.deserialize(value)
      end
      values
    end

    # Casts values like ActiveRecord's pluck: the selected attribute's type, then the model attribute
    # with the same name, then the type the database reported.
    def result_types(columns, column_types)
      projections = @selects + @aggregations.aggregations
      positional = projections.size == columns.size ? projections : []
      columns.each_with_index.map do |name, i|
        attribute_type(positional[i]) ||
          @model.attribute_types.fetch(name) { column_types[i] || ActiveRecord::Type.default_value }
      end
    end

    def load_attribute_types
      @model.attribute_types
      @selects.each { |node| attribute_type(node) }
    end

    def attribute_type(node)
      node.type_caster if node.is_a?(Arel::Attributes::Attribute) && node.able_to_type_cast?
    end

    def result_struct(columns)
      struct_key = columns.map(&:to_s)
      @result_structs[struct_key] ||= Struct.new(*struct_key.map(&:to_sym))
    end

    def parse_select_field(field)
      case field
      when Symbol
        @arel_table[field]
      when String
        Arel.sql(field)
      when Arel::Nodes::Node, Arel::Attributes::Attribute
        field
      else
        raise ArgumentError, "Unsupported select field type: #{field.class}"
      end
    end

    def resolve_column_name(column)
      case column
      when Symbol
        "#{@arel_table.name}.#{column}"
      when String
        column.include?(".") ? column : "#{@arel_table.name}.#{column}"
      else
        column.to_s
      end
    end

    def method_missing(method_name, *args, **kwargs, &block)
      if (scope_block = find_scope(method_name))
        validate_scope_arity!(method_name, scope_block, scope_arguments_for_validation(scope_block, args, kwargs))
        result = instance_exec(*args, **kwargs, &scope_block)
        result.is_a?(Builder) && !result.equal?(self) ? result : dup
      else
        super
      end
    end

    def respond_to_missing?(method_name, include_private = false)
      !!find_scope(method_name) || super
    end

    def find_scope(method_name)
      return unless model.respond_to?(:_simple_scopes)

      model._simple_scopes[method_name.to_sym]
    end

    def validate_scope_arity!(scope_name, scope_block, args)
      range = scope_argument_range(scope_block)
      provided = args.length
      return if scope_arity_matches?(range, provided)

      raise ArgumentError,
            "simple_scope :#{scope_name} expected #{scope_arity_description(range)}, provided #{provided}"
    end

    def scope_arguments_for_validation(scope_block, args, kwargs)
      return args if kwargs.empty? || scope_uses_keyword_arguments?(scope_block)

      args + [kwargs]
    end

    def scope_argument_range(scope_block)
      # Keyword argument arity has Ruby-version-specific edge cases; let Ruby raise its native error.
      return nil if scope_uses_keyword_arguments?(scope_block)

      minimum = minimum_scope_arguments(scope_block)
      maximum = maximum_scope_arguments(scope_block)

      [minimum, maximum]
    end

    def scope_uses_keyword_arguments?(scope_block)
      scope_block.parameters.any? { |kind, _name| [:key, :keyreq, :keyrest].include?(kind) }
    end

    def minimum_scope_arguments(scope_block)
      arity = scope_block.arity
      return arity if arity >= 0

      -arity - 1
    end

    def maximum_scope_arguments(scope_block)
      parameters = scope_block.parameters
      return nil if parameters.any? { |kind, _name| kind == :rest }

      parameters.count { |kind, _name| [:req, :opt].include?(kind) }
    end

    def scope_arity_matches?(range, provided)
      return true if range.nil?

      minimum, maximum = range
      return provided >= minimum if maximum.nil?

      provided.between?(minimum, maximum)
    end

    def scope_arity_description(range)
      minimum, maximum = range
      return "at least #{argument_count_description(minimum)}" if maximum.nil?
      return "exactly #{argument_count_description(minimum)}" if minimum == maximum

      "#{minimum} to #{argument_count_description(maximum)}"
    end

    def argument_count_description(count)
      "#{count} #{count == 1 ? "argument" : "arguments"}"
    end
  end
end
